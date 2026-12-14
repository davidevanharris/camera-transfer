import XCTest
import ImageIO
@testable import CameraTransfer

/// Fuzz tests for everything that reads bytes or text from outside the app: provenance (C2PA,
/// JUMBF, CBOR, DER), EXIF helpers, the FTP command parser, camera response parsers (Ricoh, OM,
/// DJI), the Wi-Fi QR code parser, and the import journal and ledger. Inputs are valid seeds
/// mutated with a fixed-seed generator, so a failure reproduces. The property is "does not crash
/// or hang" plus a few invariants. 150 iterations per target here; the deep-tests workflow runs
/// thousands (TEST_RUNNER_DEEP_FUZZ_ITERATIONS) and under Address Sanitizer.
final class DeepFuzzTests: XCTestCase {
    struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    let iterations = Int(ProcessInfo.processInfo.environment["DEEP_FUZZ_ITERATIONS"] ?? "") ?? 150

    /// Bit flips, byte changes, truncation, insertion, duplication and splices of a seed.
    static func mutate(_ seed: [UInt8], _ rng: inout Generator) -> [UInt8] {
        var bytes = seed
        let rounds = Int.random(in: 1...4, using: &rng)
        for _ in 0..<rounds {
            switch Int.random(in: 0..<8, using: &rng) {
            case 0 where !bytes.isEmpty:
                let index = Int.random(in: 0..<bytes.count, using: &rng)
                bytes[index] ^= UInt8(1 << Int.random(in: 0..<8, using: &rng))
            case 1 where !bytes.isEmpty:
                bytes[Int.random(in: 0..<bytes.count, using: &rng)] = [0x00, 0xFF, 0x7F, 0x80, 0x01][Int.random(in: 0..<5, using: &rng)]
            case 2 where !bytes.isEmpty:
                bytes = Array(bytes.prefix(Int.random(in: 0..<bytes.count, using: &rng)))
            case 3:
                let index = Int.random(in: 0...bytes.count, using: &rng)
                let count = Int.random(in: 1...16, using: &rng)
                bytes.insert(contentsOf: (0..<count).map { _ in UInt8.random(in: 0...255, using: &rng) }, at: index)
            case 4 where bytes.count > 2:
                let start = Int.random(in: 0..<(bytes.count - 1), using: &rng)
                let end = Int.random(in: (start + 1)...min(bytes.count, start + 64), using: &rng)
                bytes.insert(contentsOf: bytes[start..<end], at: Int.random(in: 0...bytes.count, using: &rng))
            case 5 where bytes.count >= 4:
                // Big length fields: write 0xFFFFFFFF or 0x7FFFFFFF somewhere.
                let index = Int.random(in: 0...(bytes.count - 4), using: &rng)
                let value: [UInt8] = Bool.random(using: &rng) ? [0xFF, 0xFF, 0xFF, 0xFF] : [0x7F, 0xFF, 0xFF, 0xFF]
                bytes.replaceSubrange(index..<(index + 4), with: value)
            case 6:
                bytes = (0..<Int.random(in: 0...96, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
            default:
                if !bytes.isEmpty { bytes.removeLast(Int.random(in: 0...min(8, bytes.count), using: &rng)) }
            }
        }
        return bytes
    }

    static func mutate(_ text: String, _ rng: inout Generator) -> String {
        let bytes = mutate(Array(text.utf8), &rng)
        return String(decoding: bytes, as: UTF8.self)
    }

    private func run(_ name: String, seeds: [[UInt8]], seed: UInt64, _ body: ([UInt8]) -> Void) {
        var rng = Generator(state: seed)
        for seedBytes in seeds { body(seedBytes) }
        for _ in 0..<iterations {
            let input = DeepFuzzTests.mutate(seeds[Int.random(in: 0..<seeds.count, using: &rng)], &rng)
            body(input)
        }
        print("DEEPFUZZ|\(name)|\(iterations + seeds.count) inputs")
    }

    // MARK: Provenance

    private var cborSeeds: [[UInt8]] {
        let raw: [[UInt8]] = [[0xA2, 0x61, 0x61, 0x01, 0x61, 0x62, 0x82, 0x02, 0x03], [0x9F, 0x01, 0x02, 0xFF],
                              [0xD8, 0x18, 0x45, 0x64, 0x49, 0x45, 0x54, 0x46], [0x83, 0x20, 0x40, 0x60],
                              [0xFB, 0x40, 0x09, 0x21, 0xFB, 0x54, 0x44, 0x2D, 0x18], [0xF9, 0x3C, 0x00]]
        return [[UInt8](CBOREncoder.encode(.integer(-5)))] + raw
    }

    func testFuzzCBOR() {
        run("CBOR", seeds: cborSeeds, seed: 1) { bytes in
            _ = try? CBORDecoder.decode(bytes)
            _ = try? CBORDecoder.decode(bytes, allowTrailing: true)
        }
    }

    /// A minimal JUMBF superbox: jumb(jumd(uuid + label) + cbor content box).
    private var jumbfSeed: [UInt8] {
        func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
            let length = UInt32(8 + payload.count)
            return [UInt8(length >> 24), UInt8((length >> 16) & 0xFF), UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)]
                + Array(type.utf8) + payload
        }
        let uuid: [UInt8] = Array("c2pa".utf8) + [0x00, 0x11, 0x00, 0x10, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71]
        let description = box("jumd", uuid + [0x03] + Array("c2pa".utf8) + [0x00])
        let content = box("cbor", [UInt8](CBOREncoder.encode(.integer(7))))
        return box("jumb", description + content)
    }

    func testFuzzJUMBFAndC2PAContainers() {
        let jumbf = jumbfSeed
        // JPEG with an APP11 segment carrying the JUMBF ("JP" common identifier, instance, sequence).
        var app11: [UInt8] = [0x4A, 0x50, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01] + jumbf
        let segmentLength = UInt16(app11.count + 2)
        app11 = [0xFF, 0xEB, UInt8(segmentLength >> 8), UInt8(segmentLength & 0xFF)] + app11
        let jpeg: [UInt8] = [0xFF, 0xD8] + app11 + [0xFF, 0xD9]
        let png: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, UInt8(jumbf.count)] + Array("caBX".utf8) + jumbf + [0, 0, 0, 0]
        let tiff: [UInt8] = [0x49, 0x49, 0x2A, 0x00, 0x08, 0, 0, 0, 0x01, 0x00, 0x6E, 0xCD, 0x07, 0x00,
                             UInt8(jumbf.count), 0, 0, 0, 0x1A, 0, 0, 0, 0, 0, 0, 0] + jumbf
        let bmff: [UInt8] = [0, 0, 0, 0x14] + Array("ftypheic".utf8) + [0, 0, 0, 0] + Array("mif1".utf8)
        run("JUMBF", seeds: [jumbf], seed: 2) { bytes in
            _ = try? JUMBFParser.parseStore(bytes)
        }
        run("C2PA containers", seeds: [jpeg, png, tiff, bmff], seed: 3) { bytes in
            let data = Data(bytes)
            _ = C2PAContainerReader.format(of: data)
            _ = C2PAContainerReader.extract(from: data)
            _ = C2PAReader.read(data: data)
        }
    }

    func testFuzzDER() {
        // SEQUENCE { SEQUENCE { INTEGER, UTCTime }, BIT STRING }
        let time = Array("260313101500Z".utf8)
        let inner: [UInt8] = [0x30, UInt8(5 + 2 + time.count), 0x02, 0x03, 0x01, 0x00, 0x01, 0x17, UInt8(time.count)] + time
        let seed: [UInt8] = [0x30, UInt8(inner.count + 4)] + inner + [0x03, 0x02, 0x00, 0xFF]
        let long: [UInt8] = [0x30, 0x82, 0x00, 0x04, 0x02, 0x02, 0x01, 0x00]
        run("DER", seeds: [seed, long], seed: 4) { bytes in
            _ = try? ProvenanceCertificate.parse(Data(bytes))
            _ = ProvenanceTimeStamp.statedTime(Data(bytes))
            _ = try? ProvenanceDER.children(of: bytes)
        }
    }

    // MARK: EXIF and metadata

    func testFuzzEXIFHelpers() {
        var rng = Generator(state: 5)
        let seeds = ["2026:03:14 18:30:45", "2026:03:14 18:30:45.123", "0000:00:00 00:00:00", "2026-03-14T18:30:45+01:00", ""]
        let keys = [kCGImagePropertyExifDictionary as String, kCGImagePropertyTIFFDictionary as String,
                    kCGImagePropertyPixelWidth as String, kCGImagePropertyPixelHeight as String,
                    kCGImagePropertyExifAuxDictionary as String, kCGImagePropertyGPSDictionary as String]
        let innerKeys = [kCGImagePropertyExifDateTimeOriginal as String, kCGImagePropertyExifSubsecTimeOriginal as String,
                         kCGImagePropertyExifOffsetTimeOriginal as String, kCGImagePropertyTIFFModel as String,
                         kCGImagePropertyTIFFMake as String, kCGImagePropertyTIFFSoftware as String,
                         kCGImagePropertyExifLensModel as String, kCGImagePropertyExifFNumber as String,
                         kCGImagePropertyExifExposureTime as String, kCGImagePropertyExifFocalLength as String,
                         kCGImagePropertyExifISOSpeedRatings as String, kCGImagePropertyExifBodySerialNumber as String]
        func value(_ rng: inout Generator) -> Any {
            switch Int.random(in: 0..<7, using: &rng) {
            case 0: return DeepFuzzTests.mutate(seeds[Int.random(in: 0..<seeds.count, using: &rng)], &rng)
            case 1: return NSNumber(value: Double.random(in: -1e9...1e9, using: &rng))
            case 2: return NSNumber(value: Int.random(in: Int.min...Int.max, using: &rng))
            case 3: return [NSNumber(value: Int.random(in: -5...100_000, using: &rng))]
            case 4: return Data((0..<8).map { _ in UInt8.random(in: 0...255, using: &rng) })
            case 5: return NSNull()
            default: return Double.nan
            }
        }
        for _ in 0..<(iterations * 4) {
            let text = DeepFuzzTests.mutate(seeds[Int.random(in: 0..<seeds.count, using: &rng)], &rng)
            _ = CaptureTimeReader.parseEXIF(text)
            _ = FirmwareVersion.parse(text)
            _ = RawPairing.stem(of: text)
            var properties: [String: Any] = [:]
            for key in keys where Bool.random(using: &rng) {
                if Bool.random(using: &rng) {
                    var inner: [String: Any] = [:]
                    for innerKey in innerKeys where Bool.random(using: &rng) { inner[innerKey] = value(&rng) }
                    properties[key] = inner
                } else {
                    properties[key] = value(&rng)
                }
            }
            _ = ImportMetadata.parse(properties)
            _ = ReportedFirmware.fromEXIF(properties)
        }
        print("DEEPFUZZ|EXIF helpers|\(iterations * 4) inputs")
    }

    // MARK: Camera protocols

    func testFuzzCameraQRCode() {
        let seeds = ["WIFI:S:GR_A1B2C3;T:WPA;P:abcd1234;;", "WIFI:T:WPA;S:my\\;net;P:pa\\\\ss;H:false;;",
                     "OIS3,1,2,ABCDEF,GHIJKL,MNOPQR,1234", "OIS1,ABCDEF,GHIJ", "WIFI:;;", "OIS3,,,,,,,"]
        run("QR Wi-Fi codes", seeds: seeds.map { Array($0.utf8) }, seed: 6) { bytes in
            _ = CameraQRCode.parse(String(decoding: bytes, as: UTF8.self))
        }
    }

    func testFuzzRicohAndOlympusParsers() {
        let photoList = Array(#"{"errCode":200,"errMsg":"OK","dirs":[{"name":"100RICOH","files":["R0001001.JPG","R0001002.DNG"]}]}"#.utf8)
        let props = Array(#"{"errCode":200,"model":"RICOH GR IV","serialNo":"00000000","firmwareVersion":"1.00","storages":[{"storageID":"in","available":true}]}"#.utf8)
        run("Ricoh JSON", seeds: [photoList, props], seed: 7) { bytes in
            let data = Data(bytes)
            _ = try? RicohParser.parsePhotoList(data)
            _ = RicohParser.parseModel(fromProps: data)
            _ = RicohParser.parseDeviceInfo(fromProps: data)
        }
        let list = "VER_100\n/DCIM/100OMSYS,P3140001.JPG,8123456,0,23662,37506\n/DCIM/100OMSYS,P3140001.ORF,20123456,0,23662,37506\n"
        let camInfo = Array("<?xml version=\"1.0\"?><caminfo><model>OM-3</model></caminfo>".utf8)
        run("Olympus list", seeds: [Array(list.utf8), camInfo], seed: 8) { bytes in
            _ = OlympusParser.parseImageList(String(decoding: bytes, as: UTF8.self))
            _ = OlympusParser.parseModel(fromCamInfo: Data(bytes))
            _ = RicohBLEDecoding.text(from: Data(bytes))
            _ = RicohBLEDecoding.powerIsOn(Data(bytes))
        }
    }

    func testFuzzDJIParsers() {
        let frame = DUMLFrame.reply(to: DJIMediaBLE.keepalive(), payload: [0x00, 0x01, 0x02]).encode()
        let seeds: [[UInt8]] = [frame, RSDK.connectionRequest(deviceID: 0x1234_5678, mac: [1, 2, 3, 4, 5, 6], verifyMode: .verdict, verifyData: 0),
                                [0x4A, 0x01, 0x10, 0x00, 0x01, 0x00, 0x00, 0x00, 0x02, 0x00, 0xAA, 0xBB],
                                Array(repeating: 0x33, count: 40), DJIPackString.encode("DCIM/DJI_001/DJI_0001.JPG")]
        run("DJI frames and payloads", seeds: seeds, seed: 9) { bytes in
            _ = DUMLFrame.decode(bytes)
            _ = DUMLFrame.scan(bytes)
            _ = RSDKFrame.decode(bytes)
            _ = DJIPackString.decode(bytes, at: 0)
            _ = DJIManifest.decode(bytes)
            _ = DJIManifest.declaredCount(bytes)
            _ = DJIManifest.countMediaPaths(bytes)
            _ = DJIBatteryPush.parse(bytes)
            _ = DJIStorageInfo.parse(bytes)
            _ = DJIListCommands.Chunk.parse(bytes)
            _ = DJIRemoteStatus.parse(bytes)
            _ = DJIRemoteStatusText.parse(bytes)
            _ = RSDK.parseConnectionRequest(bytes)
            _ = RSDK.parseConnectionResponse(bytes)
            _ = RSDK.parseVersion(bytes)
            _ = DJIMediaBLE.parsePairingReply(bytes)
            _ = DJIMediaBLE.parseStatusString(bytes)
        }
    }

    // MARK: FTP

    func testFuzzFTPCommandsStayInsideTheRoot() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ftp-fuzz-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("root", isDirectory: true)
        let outside = base.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("DCIM", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let sentinel = base.appendingPathComponent("sentinel.txt")
        try Data("keep".utf8).write(to: sentinel)
        try Data("keep".utf8).write(to: outside.appendingPathComponent("keep.txt"))
        try Data("x".utf8).write(to: root.appendingPathComponent("DCIM/a.jpg"))
        defer { try? FileManager.default.removeItem(at: base) }

        let verbs = ["USER", "PASS", "CWD", "CDUP", "PWD", "XPWD", "MKD", "XMKD", "RMD", "DELE", "STOR", "APPE", "RETR", "LIST",
                     "NLST", "MLSD", "MLST", "RNFR", "RNTO", "SIZE", "MDTM", "PORT", "EPRT", "PASV", "EPSV", "TYPE", "FEAT",
                     "OPTS", "SYST", "NOOP", "REST", "ABOR", "STRU", "MODE", "QUIT", "SITE", "HELP", "STAT", "ALLO"]
        let arguments = ["", "DCIM", "..", "../outside", "../../", "/../sentinel.txt", "DCIM/../../sentinel.txt", "DCIM/a.jpg",
                         "../outside/keep.txt", "/", "~", "x\u{0}y", String(repeating: "A", count: 600), "192,168,0,2,4,1",
                         "|1|192.168.0.2|1025|", "|2|::1|1025|", "8,8,8,8,0,21", "UTF8 ON", "I", "A", "%2e%2e/sentinel.txt",
                         "..\\sentinel.txt", "DCIM/./../outside", "new folder", "😀.jpg"]
        var rng = Generator(state: 10)
        let session = FTPSession(root: root, username: "camera", password: "secret")
        _ = session.handle(line: "USER camera")
        _ = session.handle(line: "PASS secret")
        var lines = 0
        for _ in 0..<(iterations * 6) {
            var line: String
            if Int.random(in: 0..<5, using: &rng) == 0 {
                line = DeepFuzzTests.mutate("CWD ../outside", &rng)
            } else {
                line = verbs[Int.random(in: 0..<verbs.count, using: &rng)] + " " + arguments[Int.random(in: 0..<arguments.count, using: &rng)]
            }
            if Bool.random(using: &rng) { line = line.lowercased() }
            let actions = session.handle(line: line)
            lines += 1
            for action in actions {
                if case .receiveFile(let part, let final, _) = action {
                    XCTAssertTrue(final.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path), "STOR target outside the root: \(line)")
                    XCTAssertTrue(part.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path), "partial file outside the root: \(line)")
                    _ = session.storeFinished(success: false)
                }
                if case .sendData = action { _ = session.sendFinished(success: true) }
                if case .openPassiveListener(let extended) = action {
                    _ = session.passiveListenerReady(ipv4: "192.168.0.20", port: 50_000, extended: extended)
                }
            }
            if line.uppercased().hasPrefix("QUIT") {
                _ = session.handle(line: "USER camera")
                _ = session.handle(line: "PASS secret")
            }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: sentinel.path), "a file outside the FTP root was deleted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.appendingPathComponent("keep.txt").path), "a file outside the FTP root was deleted")
        let entries = Set((try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? [])
        XCTAssertEqual(entries, ["root", "outside", "sentinel.txt"], "something was created or removed outside the FTP root")
        let outsideEntries = (try? FileManager.default.contentsOfDirectory(atPath: outside.path)) ?? []
        XCTAssertEqual(outsideEntries, ["keep.txt"], "something was created in a folder outside the FTP root")
        print("DEEPFUZZ|FTP commands|\(lines) lines")
    }

    // MARK: Import journal and ledger

    private func header(units: Int) -> ImportSessionState.Header {
        ImportSessionState.Header(sessionID: "fuzz", sourceID: "folder::/card", sourceName: "CARD", options: ImportOptions(),
                                  units: (0..<units).map { ["DCIM/100/IMG_\($0).JPG"] },
                                  unitNames: (0..<units).map { "IMG_\($0).JPG" }, startedAt: Date(timeIntervalSince1970: 1_780_000_000))
    }

    private func stagedEvent(_ index: Int) -> ImportSessionState.Event {
        let item = ImportItem(id: "DCIM/100/IMG_\(index).JPG", filename: "IMG_\(index).JPG", relativePath: "DCIM/100/IMG_\(index).JPG",
                              kind: .photo, size: 1000 + Int64(index), captureDate: Date(timeIntervalSince1970: 1_780_000_000 + Double(index)))
        return ImportSessionState.Event(unitID: item.id, status: .staged(StagedUnitRecord(files: [StagedFileRecord(item: item, stagedPath: "\(index)/IMG_\(index).JPG", sha256: nil)])))
    }

    func testFuzzJournalNeverCrashesAndKeepsCompleteLines() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("journal-fuzz-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = ImportJournal(directory: directory)
        let units = 12
        try journal.begin(header(units: units))
        for index in 0..<units { try journal.record(stagedEvent(index)) }
        try journal.record(ImportSessionState.Event(unitID: "DCIM/100/IMG_0.JPG", status: .done(assetIdentifier: "A/L0/001")))
        let folder = directory.appendingPathComponent(ImportJournal.folderName("fuzz"), isDirectory: true)
        let events = folder.appendingPathComponent("events.jsonl")
        let headerURL = folder.appendingPathComponent("header.json")
        let original = try Data(contentsOf: events)
        let originalHeader = try Data(contentsOf: headerURL)
        XCTAssertEqual(journal.load()?.stagedRecords.count, units - 1)

        var rng = Generator(state: 11)
        var truncationsChecked = 0
        for _ in 0..<iterations {
            let corruptHeader = Int.random(in: 0..<6, using: &rng) == 0
            if corruptHeader {
                try Data(DeepFuzzTests.mutate([UInt8](originalHeader), &rng)).write(to: headerURL)
                try original.write(to: events)
                _ = journal.load()
                try originalHeader.write(to: headerURL)
                continue
            }
            if Bool.random(using: &rng) {
                // A crash mid-write: the file ends somewhere inside a line.
                let cut = Int.random(in: 0...original.count, using: &rng)
                try original.prefix(cut).write(to: events)
                let state = journal.load()
                XCTAssertNotNil(state, "the header is intact, so the session must load")
                var completeLines = original.prefix(cut).filter { $0 == 0x0A }.count
                // A line cut just before its newline is still whole JSON.
                if cut < original.count && original[original.startIndex + cut] == 0x0A { completeLines += 1 }
                let expectedStaged = min(completeLines, units) - (completeLines > units ? 1 : 0)
                XCTAssertEqual(state?.stagedRecords.count, expectedStaged, "complete lines before the cut must all be kept (cut \(cut))")
                truncationsChecked += 1
            } else {
                try Data(DeepFuzzTests.mutate([UInt8](original), &rng)).write(to: events)
                _ = journal.load()
            }
        }
        print("DEEPFUZZ|import journal|\(iterations) corruptions, \(truncationsChecked) truncations checked")
    }

    /// Regression (deep-test finding): after the app was killed in the middle of writing a journal
    /// line, the next line written was glued to the torn one and both were lost when reading, so a
    /// resume could add the item again. JSONLines now ends a torn line before appending.
    func testJournalLineWrittenAfterATornLineSurvives() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("journal-torn-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let journal = ImportJournal(directory: directory)
        try journal.begin(header(units: 3))
        try journal.record(stagedEvent(0))
        // The app ends halfway through writing the next line.
        let events = directory.appendingPathComponent(ImportJournal.folderName("fuzz"), isDirectory: true).appendingPathComponent("events.jsonl")
        let handle = try FileHandle(forWritingTo: events)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"unitID":"DCIM/100/IMG_1.JPG","sta"#.utf8))
        try handle.close()
        // Relaunch and resume: unit 0 goes to Photos and is recorded done.
        try journal.record(ImportSessionState.Event(unitID: "DCIM/100/IMG_0.JPG", status: .done(assetIdentifier: "A/L0/001")))
        let state = try XCTUnwrap(journal.load())
        XCTAssertEqual(state.status(of: "DCIM/100/IMG_0.JPG"), .done(assetIdentifier: "A/L0/001"),
                       "a line written after a torn one must survive")
        XCTAssertNil(state.stagedRecords["DCIM/100/IMG_0.JPG"], "done clears the staged record")
    }

    func testLedgerEntryWrittenAfterATornLineSurvives() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-torn-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let ledger = ImportLedger(fileURL: url)
        let identity = ContentIdentity(filename: "IMG_1.JPG", size: 10, captureDate: Date(timeIntervalSince1970: 1_780_000_000),
                                       path: "DCIM/100/IMG_1.JPG", modified: nil)
        try ledger.append([ImportLedger.Entry(identity: identity, importedAt: Date(), destination: .photos, assetIdentifier: "A")])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"identity":{"filename":"IMG_2"#.utf8))
        try handle.close()
        let second = ContentIdentity(filename: "IMG_3.JPG", size: 10, captureDate: Date(timeIntervalSince1970: 1_780_000_100),
                                     path: "DCIM/100/IMG_3.JPG", modified: nil)
        let fresh = ImportLedger(fileURL: url)
        try fresh.append([ImportLedger.Entry(identity: second, importedAt: Date(), destination: .photos, assetIdentifier: "B")])
        let names = ImportLedger(fileURL: url).entries().map(\.identity.filename)
        XCTAssertTrue(names.contains("IMG_1.JPG"))
        XCTAssertTrue(names.contains("IMG_3.JPG"), "an entry written after a torn line must survive; entries: \(names)")
    }

    func testFuzzLedgerAndLinkStoreDecoding() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-fuzz-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let ledger = ImportLedger(fileURL: url)
        let entries = (0..<5).map { index in
            ImportLedger.Entry(identity: ContentIdentity(filename: "IMG_\(index).JPG", size: Int64(index), captureDate: nil,
                                                         path: nil, modified: nil),
                               importedAt: Date(timeIntervalSince1970: 1_780_000_000), destination: .photos, assetIdentifier: "id\(index)")
        }
        try ledger.append(entries)
        let original = try Data(contentsOf: url)
        var rng = Generator(state: 12)
        for _ in 0..<iterations {
            try Data(DeepFuzzTests.mutate([UInt8](original), &rng)).write(to: url)
            _ = ImportLedger(fileURL: url).entries()
            _ = PhotoLinkStore.decode(Data(DeepFuzzTests.mutate([UInt8](original), &rng)))
        }
        print("DEEPFUZZ|ledger and link store|\(iterations * 2) inputs")
    }
}
