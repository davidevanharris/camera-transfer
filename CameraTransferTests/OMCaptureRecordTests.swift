import XCTest
@testable import CameraTransfer

/// The OM SYSTEM / Olympus drive-mode and stacked-image reader (OMCaptureRecord.swift) on synthetic files built
/// by `CameraSubjectBoxFixture`: every layout, every documented value, the size fallback, and truncated, corrupt
/// and random inputs (nil or a sane value, never a crash). No real photo is used; random inputs are seeded.
final class OMCaptureRecordTests: XCTestCase {
    private func fixture(drive: [Int]? = nil, stacked: [Int]? = nil) -> CameraSubjectBoxFixture {
        var f = CameraSubjectBoxFixture()
        f.driveMode = drive
        f.stackedImage = stacked
        return f
    }

    // MARK: Layouts

    func testReadsBothTagsInEveryLayout() throws {
        for container in [CameraSubjectBoxFixture.Container.jpeg, .orf] {
            for little in [true, false] {
                for makerLittle in [true, false] {
                    for header in [CameraSubjectBoxFixture.Header.omSystem, .olympus] {
                        var f = fixture(drive: [5, 3, 0x40, 0, 4, 0], stacked: [9, 15])
                        f.container = container
                        f.littleEndian = little
                        f.makerLittleEndian = makerLittle
                        f.header = header
                        let label = "\(container) \(little) \(makerLittle) \(header)"
                        let record = try XCTUnwrap(OMCaptureRecordReader.read(data: f.data()), label)
                        XCTAssertEqual(record.driveMode, [5, 3, 0x40, 0, 4, 0], label)
                        XCTAssertEqual(record.stackedImage, [9, 15], label)
                        // The subject box is still read from the same file.
                        XCTAssertNotNil(CameraSubjectBoxReader.read(data: f.data()), label)
                    }
                }
            }
        }
    }

    func testFileWithNeitherTagGivesNil() {
        XCTAssertNil(OMCaptureRecordReader.read(data: fixture().data()))
        XCTAssertNil(OMCaptureRecordReader.read(data: Data("not a picture".utf8)))
    }

    func testWrongCountsAreIgnored() {
        XCTAssertNil(OMCaptureRecordReader.read(data: fixture(drive: [5]).data()), "DriveMode needs 2 values")
        XCTAssertNil(OMCaptureRecordReader.read(data: fixture(stacked: [9, 15, 1]).data()), "StackedImage is exactly 2")
        XCTAssertNil(OMCaptureRecordReader.read(data: fixture(stacked: [9]).data()))
        let onlyDrive = OMCaptureRecordReader.read(data: fixture(drive: [0, 0], stacked: [9]).data())
        XCTAssertEqual(onlyDrive, OMCaptureRecord(driveMode: [0, 0], stackedImage: nil))
    }

    // MARK: Meanings

    func testDocumentedStackedImageValues() {
        func kind(_ a: Int, _ b: Int) -> OMCaptureRecord.Kind? { OMCaptureRecord(stackedImage: [a, b]).kind }
        XCTAssertEqual(kind(9, 15), .focusStackResult(images: 15))
        XCTAssertEqual(kind(9, 3), .focusStackResult(images: 3))
        XCTAssertEqual(kind(8, 8), .highRes(.tripod))
        XCTAssertEqual(kind(11, 12), .highRes(.handheld))
        XCTAssertEqual(kind(11, 16), .highRes(.handheld))
        for factor in [2, 4, 8, 16, 32, 64] { XCTAssertEqual(kind(3, factor), .liveND(factor: factor)) }
        for factor in [2, 4, 8] { XCTAssertEqual(kind(13, factor), .liveGND(factor: factor)) }
        XCTAssertEqual(kind(1, 40), .liveComposite(images: 40))
        XCTAssertEqual(kind(4, 12), .liveTime(images: 12))
        XCTAssertNil(kind(0, 0), "'0 0' is No")
        XCTAssertNil(kind(3, 5), "not a documented ND")
        XCTAssertNil(kind(8, 9))
        XCTAssertNil(kind(11, 15), "not in the table")
        XCTAssertNil(kind(13, 16))
        XCTAssertNil(kind(9, 1), "a stack of one")
        XCTAssertNil(kind(5, 4), "HDR is not used")
        XCTAssertNil(kind(77, 2))
    }

    func testDriveModeValues() {
        XCTAssertEqual(OMCaptureRecord(driveMode: [5, 4, 0x40]).kind, .focusBracketFrame(shot: 4))
        XCTAssertEqual(OMCaptureRecord(driveMode: [5, 1, 0x41, 0, 4, 0]).kind, .focusBracketFrame(shot: 1), "focus and AE bits")
        XCTAssertEqual(OMCaptureRecord(driveMode: [5, 0, 0x40]).kind, .focusBracketFrame(shot: 1))
        XCTAssertNil(OMCaptureRecord(driveMode: [5, 2, 0x01]).kind, "AE bracketing only")
        XCTAssertNil(OMCaptureRecord(driveMode: [5, 2]).kind, "no mode bits")
        XCTAssertNil(OMCaptureRecord(driveMode: [1, 0x40, 0x40]).kind, "mode 1 is not bracketing")
        XCTAssertEqual(OMCaptureRecord(driveMode: [0, 0, 0, 0, 4, 0x30]).kind, .highRes(.unspecified))
        XCTAssertNil(OMCaptureRecord(driveMode: [0, 0, 0, 0, 4, 0x21]).kind, "single shot")
        // StackedImage wins over the drive mode.
        XCTAssertEqual(OMCaptureRecord(driveMode: [5, 15, 0x40], stackedImage: [9, 15]).kind, .focusStackResult(images: 15))
        XCTAssertEqual(OMCaptureRecord(driveMode: [0, 0, 0, 0, 4, 0x30], stackedImage: [8, 8]).kind, .highRes(.tripod))
    }

    func testLines() {
        XCTAssertEqual(OMCaptureRecord(stackedImage: [3, 8]).line, "Live ND8 (3 EV), from the camera")
        XCTAssertEqual(OMCaptureRecord(stackedImage: [3, 64]).line, "Live ND64 (6 EV), from the camera")
        XCTAssertEqual(OMCaptureRecord(stackedImage: [13, 2]).line, "Live GND2 (1 EV), from the camera")
        XCTAssertEqual(OMCaptureRecord(stackedImage: [8, 8]).line, "High Res Shot (tripod), from the camera")
        XCTAssertEqual(OMCaptureRecord(stackedImage: [11, 16]).line, "High Res Shot (handheld), from the camera")
        XCTAssertEqual(OMCaptureRecord(stackedImage: [9, 15]).line, "Stacked in camera from 15 frames")
        XCTAssertEqual(OMCaptureRecord(sizeSuggestsHighRes: true).line, "Looks like a High Res Shot (its size)")
        XCTAssertNil(OMCaptureRecord(driveMode: [5, 2, 0x40]).line, "the set has the label")
        XCTAssertNil(OMCaptureRecord(driveMode: [0, 0]).line)
        XCTAssertEqual(OMCaptureRecord.stops(2), 1)
        XCTAssertEqual(OMCaptureRecord.stops(32), 5)
        XCTAssertEqual(OMCaptureRecord.stops(1), 0)
    }

    // MARK: Size fallback

    func testHighResBySizeOnlyForOMFilesWithoutATag() {
        let om = "OM Digital Solutions"
        XCTAssertEqual(OMCaptureRecordReader.record(read: nil, make: om, width: 8160, height: 6120)?.kind, .highRes(.bySize))
        XCTAssertEqual(OMCaptureRecordReader.record(read: nil, make: "OLYMPUS CORPORATION", width: 10368, height: 7776)?.kind,
                       .highRes(.bySize))
        XCTAssertNil(OMCaptureRecordReader.record(read: nil, make: om, width: 5184, height: 3888), "ordinary 20 MP")
        XCTAssertNil(OMCaptureRecordReader.record(read: nil, make: "SONY", width: 9504, height: 6336), "another make")
        XCTAssertNil(OMCaptureRecordReader.record(read: nil, make: nil, width: 8160, height: 6120))
        XCTAssertNotNil(OMCaptureRecordReader.record(read: nil, make: om, width: Int.max, height: 2), "no arithmetic to overflow")
        XCTAssertNil(OMCaptureRecordReader.record(read: nil, make: om, width: -9000, height: -9000))
        let nd = OMCaptureRecord(stackedImage: [3, 8])
        XCTAssertEqual(OMCaptureRecordReader.record(read: nd, make: om, width: 8160, height: 6120), nd, "the tag wins")
        let tripod = OMCaptureRecord(stackedImage: [8, 8])
        XCTAssertEqual(OMCaptureRecordReader.record(read: tripod, make: om, width: 10368, height: 7776)?.kind, .highRes(.tripod))
        let plain = OMCaptureRecord(driveMode: [0, 0])
        XCTAssertEqual(OMCaptureRecordReader.record(read: plain, make: om, width: 8160, height: 6120)?.kind, .highRes(.bySize))
    }

    /// Every High Res Shot size in the OM-3 / OM-5 specifications, in every aspect ratio and orientation, is found by
    /// size; no single exposure (5184 × 3888 and its crops) is.
    func testEveryHighResSizeIsFoundAndNoSingleExposure() {
        let om = "OM Digital Solutions"
        func bySize(_ w: Int, _ h: Int) -> Bool { OMCaptureRecordReader.sizeSuggestsHighRes(make: om, width: w, height: h) }
        let highRes = [(10368, 7776), (8160, 6120), (5760, 4320),      // 4:3, the specification sizes
                       (5760, 3840), (5760, 3240), (4320, 4320),       // 25 MP at 3:2, 16:9, 1:1
                       (8160, 4590), (6120, 6120), (10368, 5832)]      // 50 / 80 MP crops
        for (w, h) in highRes {
            XCTAssertTrue(bySize(w, h), "\(w) × \(h)")
            XCTAssertTrue(bySize(h, w), "\(h) × \(w) (portrait)")
        }
        let single = [(5184, 3888), (5184, 3456), (5184, 2916), (3888, 3888), (4608, 3456), (4000, 3000), (1024, 768)]
        for (w, h) in single {
            XCTAssertFalse(bySize(w, h), "\(w) × \(h)")
            XCTAssertFalse(bySize(h, w), "\(h) × \(w) (portrait)")
        }
        XCTAssertFalse(bySize(0, 9000))
        XCTAssertFalse(OMCaptureRecordReader.sizeSuggestsHighRes(make: om, width: nil, height: 6120))
        XCTAssertTrue(OMCaptureRecordReader.sizeSuggestsHighRes(make: "OLYMPUS IMAGING CORP.", width: 5760, height: 4320))
        XCTAssertFalse(OMCaptureRecordReader.sizeSuggestsHighRes(make: "Other Maker", width: 5760, height: 4320))
    }

    func testAttachReadsTheFileForOMMakesOnly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("P0000001.JPG")
        try fixture(stacked: [3, 16]).data().write(to: url)

        var om = CullCaptureMetadata(cameraModel: "Model", cameraMake: "OM Digital Solutions",
                                     shot: CullShotInfo(pixelWidth: 5184, pixelHeight: 3888))
        OMCaptureRecordReader.attach(to: &om, url: url)
        XCTAssertEqual(om.shot?.omCapture?.kind, .liveND(factor: 16))

        var other = CullCaptureMetadata(cameraModel: "Model", cameraMake: "Other Maker",
                                        shot: CullShotInfo(pixelWidth: 5184, pixelHeight: 3888))
        OMCaptureRecordReader.attach(to: &other, url: url)
        XCTAssertNil(other.shot?.omCapture)

        // Stored with the capture metadata and read back.
        let decoded = try JSONDecoder().decode(CullCaptureMetadata.self, from: JSONEncoder().encode(om))
        XCTAssertEqual(decoded.shot?.omCapture, om.shot?.omCapture)
        // Entries stored before the field existed still decode.
        let old = try JSONDecoder().decode(CullShotInfo.self, from: Data(#"{"pixelWidth":10,"pixelHeight":20}"#.utf8))
        XCTAssertNil(old.omCapture)
    }

    // MARK: Malformed input

    func testEveryTruncationGivesNilOrTheFullResult() {
        for container in [CameraSubjectBoxFixture.Container.jpeg, .orf] {
            var f = fixture(drive: [5, 2, 0x40, 0, 4, 0], stacked: [9, 8])
            f.container = container
            let data = f.data()
            let full = OMCaptureRecordReader.read(data: data)
            XCTAssertNotNil(full)
            for length in 0..<data.count {
                if let result = OMCaptureRecordReader.read(data: data.prefix(length)) {
                    // A cut can drop the later tag, never change a value that is read.
                    if let drive = result.driveMode { XCTAssertEqual(drive, full?.driveMode, "\(container) cut at \(length)") }
                    if let stacked = result.stackedImage { XCTAssertEqual(stacked, full?.stackedImage, "\(container) cut at \(length)") }
                }
            }
        }
    }

    func testHostileHeaderValuesGiveNil() {
        let base = [UInt8](fixture(stacked: [9, 8]).data())
        let tiff = 12
        func patched(_ at: Int, _ bytes: [UInt8]) -> Data {
            var b = base
            b.replaceSubrange(at..<(at + bytes.count), with: bytes)
            return Data(b)
        }
        XCTAssertNotNil(OMCaptureRecordReader.read(data: Data(base)))
        XCTAssertNil(OMCaptureRecordReader.read(data: patched(tiff + 4, [0xFF, 0xFF, 0xFF, 0xFF])), "IFD0 far away")
        XCTAssertNil(OMCaptureRecordReader.read(data: patched(tiff + 8, [0xFF, 0xFF])), "IFD0 count 65535")
        XCTAssertNil(OMCaptureRecordReader.read(data: patched(tiff + 2, [0x2B, 0x00])), "bad magic")
        XCTAssertNil(OMCaptureRecordReader.read(data: patched(tiff, [0x49, 0x4D])), "bad byte order")
    }

    func testRandomCorruptionNeverCrashesAndGivesSaneValues() {
        var generator = SeededGenerator(seed: 0x0DD5_7ACC)
        var fixtures: [Data] = []
        for container in [CameraSubjectBoxFixture.Container.jpeg, .orf] {
            for little in [true, false] {
                var f = fixture(drive: [5, 7, 0x40, 0, 4, 0], stacked: [9, 7])
                f.container = container
                f.littleEndian = little
                f.makerLittleEndian = !little
                fixtures.append(f.data())
            }
        }
        var parsed = 0
        for i in 0..<4000 {
            var bytes = [UInt8](fixtures[i % fixtures.count])
            for _ in 0..<Int.random(in: 1...8, using: &generator) {
                bytes[Int.random(in: 0..<bytes.count, using: &generator)] = UInt8.random(in: 0...255, using: &generator)
            }
            if Bool.random(using: &generator) {
                bytes = Array(bytes.prefix(Int.random(in: 0...bytes.count, using: &generator)))
            }
            guard let record = OMCaptureRecordReader.read(data: Data(bytes)) else { continue }
            parsed += 1
            if let drive = record.driveMode { XCTAssertTrue((2...8).contains(drive.count), "iteration \(i)") }
            if let stacked = record.stackedImage { XCTAssertEqual(stacked.count, 2, "iteration \(i)") }
            _ = record.kind
            _ = record.line
        }
        XCTAssertGreaterThan(parsed, 50, "some corrupted files still read")
    }

    func testRandomBytesNeverCrash() {
        var generator = SeededGenerator(seed: 7)
        for i in 0..<3000 {
            let length = Int.random(in: 0...600, using: &generator)
            var bytes = (0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) }
            switch i % 4 {
            case 0 where length >= 2: bytes[0] = 0xFF; bytes[1] = 0xD8
            case 1 where length >= 4: bytes[0] = 0x4D; bytes[1] = 0x4D; bytes[2] = 0; bytes[3] = 0x2A
            default: break
            }
            _ = OMCaptureRecordReader.read(data: Data(bytes))
        }
    }
}
