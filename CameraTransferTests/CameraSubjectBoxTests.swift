import XCTest
@testable import CameraTransfer

/// The camera subject box reader (CameraSubjectBoxReader.swift) on synthetic files built in code: both byte
/// orders, both MakerNote header styles, JPEG and RAW-like containers, every orientation, the statuses seen on
/// real files, and truncated, corrupt and random inputs (which must give nil or a sane value, never a crash).
/// No real photo is used. Deterministic: random inputs come from a seeded generator.
final class CameraSubjectBoxTests: XCTestCase {
    private func assertRect(_ r: NormRect?, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                            file: StaticString = #filePath, line: UInt = #line) {
        guard let r else { return XCTFail("no rect", file: file, line: line) }
        XCTAssertEqual(r.x, x, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(r.y, y, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(r.width, w, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(r.height, h, accuracy: 1e-9, file: file, line: line)
    }

    // MARK: Layouts

    func testJPEGLittleEndianOMSystem() throws {
        let box = try XCTUnwrap(CameraSubjectBoxReader.read(data: CameraSubjectBoxFixture().data()))
        XCTAssertEqual(box.status, 257)
        XCTAssertEqual(box.kind, .animalEye)
        XCTAssertEqual(box.frameWidth, 640)
        XCTAssertEqual(box.frameHeight, 480)
        XCTAssertEqual(box.trackingMode, 0x0401)
        assertRect(box.subject, 245.0 / 640, 168.0 / 480, 218.0 / 640, 86.0 / 480)
        assertRect(box.detail, 328.0 / 640, 208.0 / 480, 12.0 / 640, 10.0 / 480)
    }

    func testEveryByteOrderAndHeaderStyleAndContainer() throws {
        let expected = try XCTUnwrap(CameraSubjectBoxReader.read(data: CameraSubjectBoxFixture().data()))
        for container in [CameraSubjectBoxFixture.Container.jpeg, .orf] {
            for header in [CameraSubjectBoxFixture.Header.omSystem, .olympus] {
                for little in [true, false] {
                    for makerLittle in [true, false] {
                        for pointer: UInt16 in [13, 4] {
                            var f = CameraSubjectBoxFixture()
                            f.container = container
                            f.header = header
                            f.littleEndian = little
                            f.makerLittleEndian = makerLittle
                            f.settingsPointerType = pointer
                            let label = "\(container) \(header) tiff-le \(little) mn-le \(makerLittle) ptr \(pointer)"
                            let box = CameraSubjectBoxReader.read(data: f.data())
                            XCTAssertEqual(box, expected, label)
                            XCTAssertEqual(CameraSubjectBoxReader.raw(data: f.data())?.values, f.values, label)
                        }
                    }
                }
            }
        }
    }

    func testJPEGWithSegmentsBeforeExif() throws {
        var f = CameraSubjectBoxFixture()
        f.leadingSegments = [CameraSubjectBoxFixture.app0(), CameraSubjectBoxFixture.app0(payload: 300)]
        XCTAssertEqual(CameraSubjectBoxReader.read(data: f.data())?.status, 257)
    }

    func testOtherMakesAndOldOlympusGiveNil() {
        // A MakerNote that is not OM SYSTEM / new-style Olympus: replace the header bytes in place.
        for replacement in ["Nikon\0\u{2}\u{10}\0\0II*\0", "OLYMP\0\u{1}\0IIxxxxxx", "FUJIFILM\u{C}\0\0\0xxxx"] {
            var bytes = [UInt8](CameraSubjectBoxFixture().data())
            let marker = Array("OM SYSTEM".utf8)
            guard let at = (0..<(bytes.count - marker.count)).first(where: { Array(bytes[$0..<($0 + marker.count)]) == marker }) else {
                return XCTFail("fixture has no header")
            }
            let r = Array(replacement.utf8).prefix(16)
            bytes.replaceSubrange(at..<(at + r.count), with: r)
            XCTAssertNil(CameraSubjectBoxReader.read(data: Data(bytes)), replacement)
        }
        XCTAssertNil(CameraSubjectBoxReader.read(data: Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0])))
        XCTAssertNil(CameraSubjectBoxReader.read(data: Data()))
    }

    // MARK: Orientation

    func testEveryOrientationMapsTheStoredBoxToTheDisplayedPicture() throws {
        // detail stored at x 328..340, y 208..218 of 640 × 480.
        let x = 328.0 / 640, y = 208.0 / 480, w = 12.0 / 640, h = 10.0 / 480
        let expected: [Int: (Double, Double, Double, Double)] = [
            1: (x, y, w, h),
            2: (1 - x - w, y, w, h),
            3: (1 - x - w, 1 - y - h, w, h),
            4: (x, 1 - y - h, w, h),
            5: (y, x, h, w),
            6: (1 - y - h, x, h, w),
            7: (1 - y - h, 1 - x - w, h, w),
            8: (y, 1 - x - w, h, w)
        ]
        for orientation in 1...8 {
            var f = CameraSubjectBoxFixture()
            f.orientation = orientation
            let box = try XCTUnwrap(CameraSubjectBoxReader.read(data: f.data()), "orientation \(orientation)")
            XCTAssertEqual(box.orientation, orientation)
            let e = try XCTUnwrap(expected[orientation])
            assertRect(box.detail, e.0, e.1, e.2, e.3)
        }
    }

    func testOrientation6MatchesTheTurnedPictureCorner() throws {
        // A box in the stored top-left corner is in the top-right corner of a picture shown turned clockwise.
        var f = CameraSubjectBoxFixture()
        f.orientation = 6
        f.values = [640, 480, 0, 0, 64, 48, 0, 0, 32, 24, 257]
        let box = try XCTUnwrap(CameraSubjectBoxReader.read(data: f.data()))
        assertRect(box.subject, 0.9, 0, 0.1, 0.1)
    }

    func testMissingOrBadOrientationIsUpright() throws {
        for orientation in [nil, 0, 9, 300] as [Int?] {
            var f = CameraSubjectBoxFixture()
            f.orientation = orientation
            let box = try XCTUnwrap(CameraSubjectBoxReader.read(data: f.data()))
            XCTAssertEqual(box.orientation, 1)
        }
    }

    // MARK: Statuses and plausibility

    func testStatusesSeenOnRealFiles() throws {
        func box(_ values: [Int]) throws -> CameraSubjectBox {
            var f = CameraSubjectBoxFixture()
            f.values = values
            return try XCTUnwrap(CameraSubjectBoxReader.read(data: f.data()))
        }
        let face = try box([640, 480, 300, 100, 80, 100, 320, 140, 12, 8, 515])
        XCTAssertEqual(face.kind, .humanFace)
        XCTAssertNotNil(face.prior?.subjectRegion)
        XCTAssertNotNil(face.prior?.eyeRegion)

        let eyeOnly = try box([640, 480, 0, 0, 0, 0, 320, 140, 12, 8, 771])
        XCTAssertEqual(eyeOnly.kind, .humanEye)
        XCTAssertNil(eyeOnly.subject)
        XCTAssertNil(eyeOnly.prior?.subjectRegion)
        XCTAssertNotNil(eyeOnly.prior?.eyeRegion)

        let animalNoEye = try box([640, 480, 235, 287, 94, 102, 0, 0, 0, 0, 260])
        XCTAssertEqual(animalNoEye.kind, .animalNoEye)
        XCTAssertNil(animalNoEye.detail)
        XCTAssertNotNil(animalNoEye.prior?.subjectRegion)
        XCTAssertNil(animalNoEye.prior?.eyeRegion)

        for status in [0, 772] {
            let nothing = try box([640, 480, 0, 0, 0, 0, 0, 0, 0, 0, status])
            XCTAssertEqual(nothing.kind, .none)
            XCTAssertNil(nothing.prior)
        }
    }

    func testUnknownStatusIsKeptRawButNeverUsed() throws {
        var f = CameraSubjectBoxFixture()
        f.values = [640, 480, 245, 168, 218, 86, 328, 208, 12, 10, 999]
        let box = try XCTUnwrap(CameraSubjectBoxReader.read(data: f.data()))
        XCTAssertEqual(box.kind, .unknown)
        XCTAssertEqual(box.status, 999)
        XCTAssertNotNil(box.subject)
        XCTAssertNotNil(box.detail)
        XCTAssertNil(box.prior)
    }

    func testNonFourByThreeGivesNil() {
        var frame = CameraSubjectBoxFixture()
        frame.values = [640, 360, 245, 168, 218, 86, 328, 208, 12, 10, 257]
        XCTAssertNil(CameraSubjectBoxReader.read(data: frame.data()), "16:9 frame")
        var zero = CameraSubjectBoxFixture()
        zero.values = [0, 0, 245, 168, 218, 86, 328, 208, 12, 10, 257]
        XCTAssertNil(CameraSubjectBoxReader.read(data: zero.data()), "empty frame")
        for (w, h) in [(5184, 2916), (5184, 3456), (3888, 3888), (3888, 5184)] {
            var stored = CameraSubjectBoxFixture()
            stored.storedWidth = w
            stored.storedHeight = h
            XCTAssertNil(CameraSubjectBoxReader.read(data: stored.data()), "stored \(w) × \(h)")
        }
    }

    func testBoxesOutsideTheFrameAreDropped() throws {
        var f = CameraSubjectBoxFixture()
        f.values = [640, 480, 600, 168, 218, 86, 328, 470, 12, 20, 257]
        let box = try XCTUnwrap(CameraSubjectBoxReader.read(data: f.data()))
        XCTAssertNil(box.subject)
        XCTAssertNil(box.detail)
        XCTAssertNil(box.prior)
    }

    func testImplausibleSizesAreNotUsed() throws {
        var f = CameraSubjectBoxFixture()
        // Subject area of a single unit (too small), eye box a third of the frame wide (not an eye).
        f.values = [640, 480, 10, 10, 1, 1, 100, 100, 220, 50, 257]
        let box = try XCTUnwrap(CameraSubjectBoxReader.read(data: f.data()))
        XCTAssertNotNil(box.subject)
        XCTAssertNotNil(box.detail)
        XCTAssertNil(box.prior)
    }

    func testEyeRegionIsTheDetailGrownByOneBoxAndClipped() throws {
        let box = try XCTUnwrap(CameraSubjectBoxReader.read(data: CameraSubjectBoxFixture().data()))
        let eye = try XCTUnwrap(box.prior?.eyeRegion)
        assertRect(eye, 316.0 / 640, 198.0 / 480, 36.0 / 640, 30.0 / 480)
        let corner = CameraSubjectBox.grown(NormRect(x: 0.01, y: 0.95, width: 0.04, height: 0.04))
        assertRect(corner, 0, 0.91, 0.09, 0.09)
    }

    // MARK: Files

    func testReadsFromAFileTheSameAsFromData() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CameraSubjectBoxTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for container in [CameraSubjectBoxFixture.Container.jpeg, .orf] {
            var f = CameraSubjectBoxFixture()
            f.container = container
            let url = folder.appendingPathComponent(container == .jpeg ? "P0000001.JPG" : "P0000001.ORF")
            try f.data().write(to: url)
            XCTAssertEqual(CameraSubjectBoxProvider.box(for: url), CameraSubjectBoxReader.read(data: f.data()))
            XCTAssertNotNil(CameraSubjectBoxProvider.prior(for: url))
        }
        // Not a type that carries it: not even opened.
        let png = folder.appendingPathComponent("P0000001.PNG")
        try CameraSubjectBoxFixture().data().write(to: png)
        XCTAssertNil(CameraSubjectBoxProvider.box(for: png))
        XCTAssertNil(CameraSubjectBoxProvider.box(for: folder.appendingPathComponent("missing.JPG")))
    }

    func testFileWithLargeSegmentsBeforeExifIsReadInParts() throws {
        // 600 KB of APP2 segments before the Exif one: past the first window and the window limit.
        var f = CameraSubjectBoxFixture()
        let app2 = Data([0xFF, 0xE2, 0xFF, 0xFF] + [UInt8](repeating: 0x20, count: 65533))
        f.leadingSegments = Array(repeating: app2, count: 10)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CameraSubjectBoxTests-\(UUID().uuidString).JPG")
        try f.data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(CameraSubjectBoxProvider.box(for: url)?.status, 257)
    }

    // MARK: Malformed input

    func testEveryTruncationGivesNilOrTheFullResult() {
        for container in [CameraSubjectBoxFixture.Container.jpeg, .orf] {
            var f = CameraSubjectBoxFixture()
            f.container = container
            let data = f.data()
            let full = CameraSubjectBoxReader.read(data: data)
            XCTAssertNotNil(full)
            for length in 0..<data.count {
                let result = CameraSubjectBoxReader.read(data: data.prefix(length))
                if let result { XCTAssertEqual(result, full, "\(container) cut at \(length)") }
            }
        }
    }

    func testHostileCountsAndOffsetsGiveNil() {
        let base = [UInt8](CameraSubjectBoxFixture().data())
        // Little-endian TIFF starts at 12 in the fixture JPEG (SOI 2, APP1 header 4, "Exif\0\0" 6).
        let tiff = 12
        func patched(_ at: Int, _ bytes: [UInt8]) -> Data {
            var b = base
            b.replaceSubrange(at..<(at + bytes.count), with: bytes)
            return Data(b)
        }
        XCTAssertNil(CameraSubjectBoxReader.read(data: patched(tiff + 4, [0xFF, 0xFF, 0xFF, 0xFF])), "IFD0 far away")
        XCTAssertNil(CameraSubjectBoxReader.read(data: patched(tiff + 8, [0xFF, 0xFF])), "IFD0 count 65535")
        XCTAssertNil(CameraSubjectBoxReader.read(data: patched(tiff + 2, [0x2B, 0x00])), "bad magic")
        XCTAssertNil(CameraSubjectBoxReader.read(data: patched(tiff, [0x49, 0x4D])), "bad byte order")
        XCTAssertNil(CameraSubjectBoxReader.read(data: patched(4, [0x00, 0x01])), "APP1 length too short")
    }

    func testRandomCorruptionNeverCrashesAndGivesSaneBoxes() {
        var generator = SeededGenerator(seed: 0x0B5E_55ED)
        var fixtures: [Data] = []
        for container in [CameraSubjectBoxFixture.Container.jpeg, .orf] {
            for little in [true, false] {
                var f = CameraSubjectBoxFixture()
                f.container = container
                f.littleEndian = little
                f.makerLittleEndian = !little
                fixtures.append(f.data())
            }
        }
        var parsed = 0
        for i in 0..<4000 {
            var bytes = [UInt8](fixtures[i % fixtures.count])
            let flips = Int.random(in: 1...8, using: &generator)
            for _ in 0..<flips {
                let at = Int.random(in: 0..<bytes.count, using: &generator)
                bytes[at] = UInt8.random(in: 0...255, using: &generator)
            }
            if Bool.random(using: &generator) {
                bytes = Array(bytes.prefix(Int.random(in: 0...bytes.count, using: &generator)))
            }
            guard let box = CameraSubjectBoxReader.read(data: Data(bytes)) else { continue }
            parsed += 1
            for r in [box.subject, box.detail, box.prior?.eyeRegion, box.prior?.subjectRegion].compactMap({ $0 }) {
                XCTAssertTrue(r.x >= 0 && r.y >= 0 && r.width > 0 && r.height > 0, "iteration \(i)")
                XCTAssertTrue(r.x + r.width <= 1 + 1e-9 && r.y + r.height <= 1 + 1e-9, "iteration \(i)")
            }
        }
        XCTAssertGreaterThan(parsed, 50, "some corrupted files still read (the fuzz reaches the interpretation)")
    }

    func testRandomBytesNeverCrash() {
        var generator = SeededGenerator(seed: 42)
        for i in 0..<3000 {
            let length = Int.random(in: 0...600, using: &generator)
            var bytes = (0..<length).map { _ in UInt8.random(in: 0...255, using: &generator) }
            // Half of them look like a JPEG or a TIFF so the parser gets past the first check.
            switch i % 4 {
            case 0 where length >= 2: bytes[0] = 0xFF; bytes[1] = 0xD8
            case 1 where length >= 4: bytes[0] = 0x49; bytes[1] = 0x49; bytes[2] = 0x2A; bytes[3] = 0
            default: break
            }
            _ = CameraSubjectBoxReader.read(data: Data(bytes))
        }
    }
}
