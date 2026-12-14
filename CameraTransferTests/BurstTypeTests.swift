import XCTest
@testable import CameraTransfer

/// Drive mode from the Olympus / OM System maker note, focus stacks the camera recorded, and the
/// "Burst type" description.
final class BurstTypeTests: XCTestCase {
    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "b\(n)") }

    // MARK: Synthetic files

    private func u16(_ value: Int, big: Bool = false) -> [UInt8] {
        let low = UInt8(value & 0xFF), high = UInt8((value >> 8) & 0xFF)
        return big ? [high, low] : [low, high]
    }

    private func u32(_ value: Int, big: Bool = false) -> [UInt8] {
        let bytes = (0..<4).map { UInt8((value >> (8 * $0)) & 0xFF) }
        return big ? bytes.reversed() : bytes
    }

    /// One 12-byte IFD entry.
    private func entry(_ tag: Int, type: Int, count: Int, value: [UInt8], big: Bool = false) -> [UInt8] {
        u16(tag, big: big) + u16(type, big: big) + u32(count, big: big) + Array((value + [0, 0, 0, 0]).prefix(4))
    }

    /// A maker note: header, main IFD with the Camera Settings pointer (0x2020), then the Camera Settings
    /// IFD with DriveMode (0x0600), optionally StackedImage (0x0804) and FocusBracketStepSize (0x0308).
    /// Offsets are relative to the start of the note.
    private func makerNote(header: [UInt8], drive: [Int], stacked: [Int]? = nil, step: Int? = nil, big: Bool = false) -> [UInt8] {
        let mainIFD = header.count
        let settingsIFD = mainIFD + 2 + 12 + 4
        let settingsCount = 1 + (stacked == nil ? 0 : 1) + (step == nil ? 0 : 1)
        let data = settingsIFD + 2 + settingsCount * 12 + 4
        let driveBytes = drive.flatMap { u16($0, big: big) }
        let stackedBytes = (stacked ?? []).flatMap { u32($0, big: big) }
        var note = header
        note += u16(1, big: big) + entry(0x2020, type: 13, count: 1, value: u32(settingsIFD, big: big), big: big) + u32(0)
        note += u16(settingsCount, big: big)
        if let step { note += entry(0x0308, type: 1, count: 1, value: [UInt8(step)], big: big) }
        note += entry(0x0600, type: 3, count: drive.count, value: u32(data, big: big), big: big)
        if stacked != nil { note += entry(0x0804, type: 4, count: 2, value: u32(data + driveBytes.count, big: big), big: big) }
        note += u32(0)
        note += driveBytes + stackedBytes
        return note
    }

    /// A TIFF structure: header, IFD0 with the EXIF pointer, EXIF IFD with the MakerNote.
    private func tiff(note: [UInt8], magic: [UInt8] = [0x2A, 0x00]) -> [UInt8] {
        let exifIFD = 8 + 2 + 12 + 4
        let noteOffset = exifIFD + 2 + 12 + 4
        var bytes: [UInt8] = [0x49, 0x49] + magic + u32(8)
        bytes += u16(1) + entry(0x8769, type: 4, count: 1, value: u32(exifIFD)) + u32(0)
        bytes += u16(1) + entry(0x927C, type: 7, count: note.count, value: u32(noteOffset)) + u32(0)
        return bytes + note
    }

    private func jpeg(tiff: [UInt8]) -> Data {
        let app0: [UInt8] = [0xFF, 0xE0, 0x00, 0x04, 0x4A, 0x46]
        let exif = Array("Exif\0\0".utf8) + tiff
        let length = exif.count + 2
        return Data([0xFF, 0xD8] + app0 + [0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)] + exif + [0xFF, 0xDA, 0x00, 0x02])
    }

    private let omSystem = Array("OM SYSTEM\0\0\0".utf8) + [0x49, 0x49, 0x04, 0x00]
    private let olympus = Array("OLYMPUS\0".utf8) + [0x49, 0x49, 0x03, 0x00]

    // MARK: Maker note

    func testFocusBracketingFrameInAnOMSystemJPEG() throws {
        // Mode 5 (bracketing), shot 3, bits 0x40 (focus), electronic shutter.
        let note = makerNote(header: omSystem, drive: [5, 3, 0x40, 0, 4, 0x21], step: 5)
        let drive = try XCTUnwrap(OlympusMakerNote.driveInfo(head: jpeg(tiff: tiff(note: note))))
        XCTAssertEqual(drive.kind, .focusBracket)
        XCTAssertEqual(drive.name, "Focus bracketing")
        XCTAssertEqual(drive.shotNumber, 3)
        XCTAssertEqual(drive.focusStep, 5)
        XCTAssertNil(drive.stackedFrom)
        XCTAssertTrue(drive.isFocusBracketSource)
        XCTAssertEqual(drive.raw, [5, 3, 0x40, 0, 4, 0x21])
    }

    func testStackedResultAndProCaptureInARawFile() throws {
        // ORF: TIFF structure from byte 0, magic "RO"; an "OLYMPUS\0II" maker note.
        let stacked = makerNote(header: olympus, drive: [5, 15, 0x40, 0, 4, 0x21], stacked: [9, 15])
        let result = try XCTUnwrap(OlympusMakerNote.driveInfo(head: Data(tiff(note: stacked, magic: [0x52, 0x4F]))))
        XCTAssertEqual(result.stackedFrom, 15)
        XCTAssertFalse(result.isFocusBracketSource)

        let proCapture = makerNote(header: olympus, drive: [1, 7, 0, 0, 4, 0x49], stacked: [0, 0])
        let drive = try XCTUnwrap(OlympusMakerNote.driveInfo(head: Data(tiff(note: proCapture, magic: [0x52, 0x4F]))))
        XCTAssertEqual(drive.kind, .proCapture)
        XCTAssertEqual(drive.name, "ProCap SH2")
        XCTAssertEqual(drive.shotNumber, 7)
        XCTAssertNil(drive.stackedFrom)
    }

    func testBigEndianMakerNote() throws {
        let header = Array("OLYMPUS\0".utf8) + [0x4D, 0x4D, 0x00, 0x03]
        let note = makerNote(header: header, drive: [1, 0, 0, 0, 0, 0x23], big: true)
        let drive = try XCTUnwrap(OlympusMakerNote.driveInfo(head: jpeg(tiff: tiff(note: note))))
        XCTAssertEqual(drive.kind, .sequential)
        XCTAssertEqual(drive.name, "Sequential H")
        XCTAssertNil(drive.shotNumber)
    }

    func testDriveModeNames() {
        XCTAssertEqual(OlympusMakerNote.decode(driveMode: [0, 0]).name, "Single shot")
        XCTAssertEqual(OlympusMakerNote.decode(driveMode: [1, 2]).kind, .sequential)
        XCTAssertEqual(OlympusMakerNote.decode(driveMode: [5, 1, 0x01]).name, "AE bracketing")
        XCTAssertEqual(OlympusMakerNote.decode(driveMode: [5, 1, 0x01]).kind, .bracket)
        XCTAssertEqual(OlympusMakerNote.decode(driveMode: [5, 1, 0x41]).name, "AE+Focus bracketing")
        XCTAssertEqual(OlympusMakerNote.decode(driveMode: [5, 1, 0x41]).kind, .focusBracket)
        XCTAssertEqual(OlympusMakerNote.decode(driveMode: [0, 0, 0, 0, 4, 0x48]).name, "ProCap SH1")
        XCTAssertEqual(OlympusMakerNote.decode(driveMode: [0, 0, 0, 0, 4, 0x28]).name, "Sequential SH1")
        XCTAssertEqual(OlympusMakerNote.decode(driveMode: [0, 0, 0, 0, 4, 0x7F]).kind, .other)
        // "3 8" is Live ND, not a focus stack.
        XCTAssertNil(OlympusMakerNote.decode(driveMode: [0, 0], stackedImage: [3, 8]).stackedFrom)
    }

    func testNothingFromOtherOrDamagedFiles() {
        XCTAssertNil(OlympusMakerNote.driveInfo(head: Data()))
        XCTAssertNil(OlympusMakerNote.driveInfo(head: Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0])))
        // A maker note of another make.
        let other = Array("SONY DSC \0\0\0".utf8) + [UInt8](repeating: 0, count: 40)
        XCTAssertNil(OlympusMakerNote.driveInfo(head: jpeg(tiff: tiff(note: other))))
        // Cut off in the middle of the maker note.
        let whole = jpeg(tiff: tiff(note: makerNote(header: omSystem, drive: [5, 3, 0x40, 0, 4, 0x21])))
        XCTAssertNil(OlympusMakerNote.driveInfo(head: whole.prefix(whole.count - 20)))
        XCTAssertTrue(OlympusMakerNote.isLikelyMake("OM Digital Solutions"))
        XCTAssertTrue(OlympusMakerNote.isLikelyMake("OLYMPUS CORPORATION"))
        XCTAssertFalse(OlympusMakerNote.isLikelyMake("SONY"))
        XCTAssertFalse(OlympusMakerNote.isLikelyMake(nil))
    }

    // MARK: Focus stacks the camera recorded

    private func frame(_ n: Int, drive: CullDriveInfo?, time: Double? = nil, size: (Int, Int) = (5184, 3888)) -> FocusStackFrame {
        var shot = CullShotInfo(exposureTime: 1.0 / 100, fNumber: 4, iso: 200, focalLength: 60,
                                pixelWidth: size.0, pixelHeight: size.1)
        shot.drive = drive
        // The same sharp region and framing in every frame: nothing for the picture heuristic to find.
        return FocusStackFrame(id: id(n), time: time ?? Double(n) * 0.1, shot: shot,
                               focusGrid: (0..<9).map { $0 == 4 ? 10 : 1 },
                               subjectCentre: NormPoint(x: 0.5, y: 0.5),
                               featurePrint: FeaturePrintMath.quantize([1, 0.1, 0]))
    }

    private func bracket(_ shot: Int) -> CullDriveInfo {
        OlympusMakerNote.decode(driveMode: [5, shot, 0x40, 0, 4, 0x21])
    }

    func testFocusBracketingIsAStackEvenWhenThePicturesDoNotShowIt() throws {
        let frames = (0..<14).map { frame($0, drive: bracket($0 + 1)) }
        let set = try XCTUnwrap(FocusStackDetector.detect(frames.shuffled()))
        XCTAssertEqual(set.evidence, .cameraMode)
        XCTAssertEqual(set.sources, (0..<14).map(id))
        XCTAssertNil(set.result)
        // Without the camera's record the same frames are an ordinary burst.
        XCTAssertNil(FocusStackDetector.detect((0..<14).map { frame($0, drive: nil) }))
    }

    func testStackedResultMarkedByTheCamera() throws {
        var frames = (0..<15).map { frame($0, drive: bracket($0 + 1)) }
        frames.append(frame(15, drive: OlympusMakerNote.decode(driveMode: [5, 15, 0x40, 0, 4, 0x21], stackedImage: [9, 15]),
                            size: (4838, 3628)))
        let set = try XCTUnwrap(FocusStackDetector.detect(frames))
        XCTAssertEqual(set.evidence, .cameraMode)
        XCTAssertEqual(set.sources.count, 15)
        XCTAssertEqual(set.result, id(15))
        XCTAssertTrue(set.resultCertain)
        XCTAssertEqual(BurstType.describe(frames: frames.map { BurstTypeFrame(time: $0.time, hasSubsecond: true, drive: $0.shot?.drive) }, stack: set),
                       "Focus stack · 15 images + stacked result")
    }

    func testOnlyTheResultIsMarked() throws {
        // The sources carry no bracketing flag: the frames before the marked result are its sources.
        var frames = (0..<8).map { frame($0, drive: OlympusMakerNote.decode(driveMode: [0, 0, 0, 0, 4, 0x21])) }
        frames.append(frame(8, drive: OlympusMakerNote.decode(driveMode: [0, 0, 0, 0, 4, 0x21], stackedImage: [9, 8])))
        let set = try XCTUnwrap(FocusStackDetector.detect(frames))
        XCTAssertEqual(set.sources.count, 8)
        XCTAssertEqual(set.result, id(8))
        // More frames than the camera says it stacked: not this stack.
        var tooMany = (0..<8).map { frame($0, drive: nil) }
        tooMany.append(frame(8, drive: OlympusMakerNote.decode(driveMode: [0, 0], stackedImage: [9, 3])))
        XCTAssertNil(FocusStackDetector.fromCameraMode(FocusStackDetector.sorted(tooMany)))
    }

    func testOtherFramesOfTheBurstStayOutOfTheStack() throws {
        let sequential = OlympusMakerNote.decode(driveMode: [1, 0, 0, 0, 4, 0x23])
        let frames = [frame(0, drive: sequential), frame(1, drive: sequential)] + (2..<7).map { frame($0, drive: bracket($0 - 1)) }
        let set = try XCTUnwrap(FocusStackDetector.detect(frames))
        XCTAssertEqual(set.sources, (2..<7).map(id))
        // One bracketing frame alone is not a stack.
        XCTAssertNil(FocusStackDetector.fromCameraMode([frame(0, drive: sequential), frame(1, drive: bracket(1))]))
    }

    func testExplanationNamesTheCameraRecord() {
        let why = CullStackWhy(count: 14, evidence: .cameraMode, option: .keepAll, isResult: false, resultCertain: false,
                               hasResult: false, isBestSource: true)
        XCTAssertEqual(CullExplainer.stackExplanation(why),
                       "Best source frame (sharpest on the subject) of a focus stack of 14 frames (the camera recorded focus bracketing). All its frames are kept.")
    }

    // MARK: Burst type

    private func sequence(_ count: Int, every gap: Double, drive: CullDriveInfo? = nil, subsecond: Bool = true) -> [BurstTypeFrame] {
        (0..<count).map { BurstTypeFrame(time: 1000 + Double($0) * gap, hasSubsecond: subsecond, drive: drive) }
    }

    func testProCaptureWithItsMeasuredRate() {
        let proCapture = OlympusMakerNote.decode(driveMode: [1, 1, 0, 0, 4, 0x49])
        XCTAssertEqual(BurstType.describe(frames: sequence(14, every: 0.04, drive: proCapture), stack: nil), "ProCap SH2 · 25 fps")
        XCTAssertEqual(BurstType.describe(frames: sequence(30, every: 0.02, drive: proCapture), stack: nil), "ProCap SH2 · 50 fps")
        // No sub-second times: the mode without a rate.
        XCTAssertEqual(BurstType.describe(frames: sequence(5, every: 1, drive: proCapture, subsecond: false), stack: nil), "ProCap SH2")
    }

    func testRateFromTimesStoredInHundredths() {
        // 120 fps with times rounded to 0.01 s: gaps of 0 and 0.01 s, the span still gives the rate.
        let frames = (0..<25).map { BurstTypeFrame(time: 1000 + (Double($0) / 120 * 100).rounded(.down) / 100, hasSubsecond: true, drive: nil) }
        XCTAssertEqual(BurstType.describe(frames: frames, stack: nil), "Sequential · 120 fps")
    }

    func testSequenceOfACameraWithoutADriveModeRecord() {
        XCTAssertEqual(BurstType.describe(frames: sequence(6, every: 0.125), stack: nil), "Sequential · 8 fps")
        XCTAssertEqual(BurstType.describe(frames: sequence(6, every: 0.11), stack: nil), "Sequential · about 9.1 fps")
        // A pause while the buffer clears does not change the rate.
        var paused = sequence(9, every: 0.1)
        paused.append(BurstTypeFrame(time: 1002.5, hasSubsecond: true, drive: nil))
        XCTAssertEqual(BurstType.describe(frames: paused, stack: nil), "Sequential · 10 fps")
    }

    func testNothingToSay() {
        XCTAssertNil(BurstType.describe(frames: sequence(1, every: 0.1), stack: nil))
        XCTAssertNil(BurstType.describe(frames: sequence(4, every: 0.1, subsecond: false), stack: nil))
        XCTAssertNil(BurstType.describe(frames: sequence(4, every: 3), stack: nil), "too slow to be a sequence")
        XCTAssertNil(BurstType.describe(frames: sequence(2, every: 0.1), stack: nil), "two frames give no rate")
        let single = OlympusMakerNote.decode(driveMode: [0, 0, 0, 0, 4, 0x21])
        XCTAssertNil(BurstType.describe(frames: sequence(4, every: 3, drive: single), stack: nil))
    }

    func testFocusStackWording() {
        let frames = sequence(15, every: 0.1)
        let sources = (0..<15).map(id)
        XCTAssertEqual(BurstType.describe(frames: frames, stack: FocusStackSet(sources: sources, result: nil, resultCertain: false, evidence: .cameraMode)),
                       "Focus stack · 15 images")
        XCTAssertEqual(BurstType.describe(frames: frames, stack: FocusStackSet(sources: sources, result: nil, resultCertain: false, evidence: .heuristic)),
                       "Looks like a focus stack · 15 images")
        // Treated as a normal burst by the user: the camera's mode and the rate.
        XCTAssertEqual(BurstType.describe(frames: sequence(15, every: 0.1, drive: bracket(1)), stack: nil), "Focus bracketing · 10 fps")
    }
}
