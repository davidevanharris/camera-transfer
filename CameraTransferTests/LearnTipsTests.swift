import XCTest
@testable import CameraTransfer

// Learn tips: the maker-note reader on synthetic files (never a real photo), the habit counts, the recent
// view and retirement, capping and grouping, dismissal over time, and the guide setups the rules name.

// MARK: - Synthetic files

/// Writes IFDs the way a camera does: entries, then the values that do not fit in four bytes.
private struct IFDWriter {
    var little: Bool

    struct Entry {
        var tag: UInt16
        var type: UInt16
        var count: UInt32
        var value: [UInt8]
    }

    func u16(_ value: UInt16) -> [UInt8] {
        little ? [UInt8(value & 0xFF), UInt8(value >> 8)] : [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    func u32(_ value: UInt32) -> [UInt8] {
        let bytes = [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 24)]
        return little ? bytes : bytes.reversed()
    }

    func shorts(_ values: [UInt16]) -> [UInt8] { values.flatMap(u16) }
    func longs(_ values: [UInt32]) -> [UInt8] { values.flatMap(u32) }

    /// The IFD placed at `position` (in the offsets' frame of reference); its external values follow it.
    func ifd(_ entries: [Entry], at position: Int) -> [UInt8] {
        let sorted = entries.sorted { $0.tag < $1.tag }
        var head = u16(UInt16(sorted.count))
        var tail: [UInt8] = []
        let dataStart = position + 2 + sorted.count * 12 + 4
        for entry in sorted {
            head += u16(entry.tag) + u16(entry.type) + u32(entry.count)
            if entry.value.count <= 4 {
                head += entry.value + Array(repeating: 0, count: 4 - entry.value.count)
            } else {
                head += u32(UInt32(dataStart + tail.count))
                tail += entry.value
                if tail.count % 2 == 1 { tail.append(0) }
            }
        }
        return head + u32(0) + tail
    }
}

private enum SyntheticPhoto {
    struct OM {
        var header = "OM SYSTEM"
        var little = true
        var focus: [UInt16]? = [0, 0x04]
        var detection: UInt16? = 0x401
        var drive: [UInt16]? = [0, 0, 0, 0, 4, 0x41]
        var stabilisation: UInt32? = 4
        var stacked: [UInt32]? = [0, 0]
    }

    /// An OM System or Olympus maker note (offsets from its own start).
    static func olympusNote(_ om: OM) -> [UInt8] {
        let w = IFDWriter(little: om.little)
        let headerLength = om.header == "OM SYSTEM" ? 16 : 12
        var header = Array(om.header.utf8) + [0]
        while header.count < headerLength - 4 { header.append(0) }
        header += (om.little ? Array("II".utf8) : Array("MM".utf8)) + (om.header == "OM SYSTEM" ? [4, 0] : [3, 0])
        var settings: [IFDWriter.Entry] = []
        if let focus = om.focus { settings.append(.init(tag: 0x0301, type: 3, count: UInt32(focus.count), value: w.shorts(focus))) }
        if let detection = om.detection { settings.append(.init(tag: 0x0309, type: 3, count: 1, value: w.shorts([detection]))) }
        if let drive = om.drive { settings.append(.init(tag: 0x0600, type: 3, count: UInt32(drive.count), value: w.shorts(drive))) }
        if let stabilisation = om.stabilisation { settings.append(.init(tag: 0x0604, type: 4, count: 1, value: w.longs([stabilisation]))) }
        if let stacked = om.stacked { settings.append(.init(tag: 0x0804, type: 4, count: 2, value: w.longs(stacked))) }
        let mainAt = headerLength
        let settingsAt = mainAt + 2 + 12 + 4
        let main = w.ifd([.init(tag: 0x2020, type: 13, count: 1, value: w.longs([UInt32(settingsAt)]))], at: mainAt)
        return header + main + w.ifd(settings, at: settingsAt)
    }

    /// A Sony maker note placed at `position` from the TIFF header (its offsets count from there).
    static func sonyNote(at position: Int, little: Bool, focus: UInt8 = 3, area: UInt8 = 0, steady: UInt32 = 1, release: UInt16 = 2) -> [UInt8] {
        let w = IFDWriter(little: little)
        let header = Array("SONY DSC ".utf8) + [0, 0, 0]
        let entries: [IFDWriter.Entry] = [
            .init(tag: 0x201B, type: 1, count: 1, value: [focus]),
            .init(tag: 0x201C, type: 1, count: 1, value: [area]),
            .init(tag: 0xB026, type: 4, count: 1, value: w.longs([steady])),
            .init(tag: 0xB049, type: 3, count: 1, value: w.shorts([release]))
        ]
        return header + w.ifd(entries, at: position + 12)
    }

    /// A TIFF block: IFD0 → Exif IFD → MakerNote. `note` builds the maker note at the offset it is given.
    static func tiff(little: Bool, note: (Int) -> [UInt8]) -> [UInt8] {
        let w = IFDWriter(little: little)
        let header = (little ? Array("II".utf8) : Array("MM".utf8)) + w.u16(42) + w.u32(8)
        let exifAt = 8 + 2 + 12 + 4
        let noteAt = exifAt + 2 + 12 + 4
        let makerNote = note(noteAt)
        let ifd0 = w.ifd([.init(tag: 0x8769, type: 4, count: 1, value: w.longs([UInt32(exifAt)]))], at: 8)
        let exif = w.ifd([.init(tag: 0x927C, type: 7, count: UInt32(makerNote.count), value: w.longs([UInt32(noteAt)]))], at: exifAt)
        return header + ifd0 + exif + makerNote
    }

    /// A JPEG holding only an APP1 Exif segment (no image data: only the metadata is read).
    static func jpeg(_ tiff: [UInt8]) -> Data {
        let payload = Array("Exif".utf8) + [0, 0] + tiff
        let length = UInt16(payload.count + 2)
        return Data([0xFF, 0xD8, 0xFF, 0xE1, UInt8(length >> 8), UInt8(length & 0xFF)] + payload + [0xFF, 0xD9])
    }

    static func omJPEG(_ om: OM = OM()) -> Data { jpeg(tiff(little: om.little) { _ in olympusNote(om) }) }
}

// MARK: - Maker notes

final class LearnMakerNotesTests: XCTestCase {
    func testReadsOMSystemSettings() throws {
        let settings = try XCTUnwrap(LearnMakerNotes.read(SyntheticPhoto.omJPEG(), family: .omSystem))
        XCTAssertEqual(settings.afMode, .continuous, "bit 2 of FocusMode's second value is C-AF")
        XCTAssertEqual(settings.detection, .birds)
        XCTAssertEqual(settings.detectionFound, true)
        XCTAssertEqual(settings.drive, .proCapture, "shooting mode 0x41 is Pro Capture High")
        XCTAssertEqual(settings.stabilisation, true)
        XCTAssertTrue(settings.stackedRead)
        XCTAssertNil(settings.stacked, "0 0 is a normal photo")
    }

    func testReadsOlympusHeaderBigEndianAndOtherValues() throws {
        var om = SyntheticPhoto.OM()
        om.header = "OLYMPUS"
        om.little = false
        om.focus = [10]
        om.detection = 0
        om.drive = [5, 0, 1 << 6]
        om.stabilisation = 0
        om.stacked = [9, 8]
        let settings = try XCTUnwrap(LearnMakerNotes.read(SyntheticPhoto.omJPEG(om), family: .omSystem))
        XCTAssertEqual(settings.afMode, .manual)
        XCTAssertEqual(settings.detection, .off)
        XCTAssertEqual(settings.drive, .focusBracketing)
        XCTAssertEqual(settings.stabilisation, false)
        XCTAssertEqual(settings.stacked, .focusStacked)
    }

    func testOMValueTables() {
        XCTAssertEqual(LearnMakerNotes.olympusFocus([0]), .single)
        XCTAssertEqual(LearnMakerNotes.olympusFocus([2]), .continuous)
        XCTAssertNil(LearnMakerNotes.olympusFocus([4]), "face detect says nothing about S or C")
        XCTAssertEqual(LearnMakerNotes.olympusFocus([0, 0x11]), .single, "S-AF+MF")
        XCTAssertEqual(LearnMakerNotes.olympusDrive([1]), .sequential)
        XCTAssertEqual(LearnMakerNotes.olympusDrive([0, 0, 0, 0, 0, 0x30]), .highRes)
        XCTAssertEqual(LearnMakerNotes.olympusDrive([0, 0, 0, 0, 4, 0x29]), .sequential)
        XCTAssertNil(LearnMakerNotes.olympusDrive([0, 0, 0, 0, 4, 0x99]), "unknown modes are not guessed")
        XCTAssertEqual(LearnMakerNotes.olympusDrive([5, 0, 1]), .bracketing)
        XCTAssertEqual(LearnMakerNotes.olympusDetection(0x600).0, .people)
        XCTAssertEqual(LearnMakerNotes.olympusDetection(0x600).1, false)
        XCTAssertEqual(LearnMakerNotes.olympusDetection(0x501).0, .animals)
        XCTAssertNil(LearnMakerNotes.olympusDetection(0x900).0)
        XCTAssertEqual(LearnMakerNotes.olympusStacked(3), .liveND)
        XCTAssertEqual(LearnMakerNotes.olympusStacked(11), .highResHandheld)
        XCTAssertNil(LearnMakerNotes.olympusStacked(0))
    }

    func testReadsSonySettingsBothByteOrders() throws {
        for little in [true, false] {
            let data = SyntheticPhoto.jpeg(SyntheticPhoto.tiff(little: little) { SyntheticPhoto.sonyNote(at: $0, little: little) })
            let settings = try XCTUnwrap(LearnMakerNotes.read(data, family: .sony), "little endian: \(little)")
            XCTAssertEqual(settings.afMode, .continuous)
            XCTAssertEqual(settings.afAreaWide, true)
            XCTAssertEqual(settings.stabilisation, true)
            XCTAssertEqual(settings.drive, .sequential)
        }
        let other = SyntheticPhoto.jpeg(SyntheticPhoto.tiff(little: true) {
            SyntheticPhoto.sonyNote(at: $0, little: true, focus: 2, area: 3, steady: 0, release: 0)
        })
        let settings = try XCTUnwrap(LearnMakerNotes.read(other, family: .sony))
        XCTAssertEqual(settings.afMode, .single)
        XCTAssertEqual(settings.afAreaWide, false)
        XCTAssertEqual(settings.stabilisation, false)
        XCTAssertEqual(settings.drive, .single)
    }

    func testOtherCamerasAndWrongMakersGiveNothing() {
        XCTAssertNil(LearnMakerNotes.read(SyntheticPhoto.omJPEG(), family: .ricohGR))
        XCTAssertNil(LearnMakerNotes.read(SyntheticPhoto.omJPEG(), family: .sony), "an OM note is not read as Sony")
        XCTAssertNil(LearnMakerNotes.read(Data(), family: .omSystem))
        XCTAssertNil(LearnMakerNotes.read(Data([0xFF, 0xD8, 0xFF, 0xD9]), family: .omSystem))
    }

    /// Every truncation and every single damaged byte of the synthetic files: never a crash.
    func testDamagedFilesNeverCrash() {
        let files = [SyntheticPhoto.omJPEG(),
                     SyntheticPhoto.jpeg(SyntheticPhoto.tiff(little: false) { SyntheticPhoto.sonyNote(at: $0, little: false) })]
        for (index, file) in files.enumerated() {
            let family: LearnCameraFamily = index == 0 ? .omSystem : .sony
            for length in 0...file.count { _ = LearnMakerNotes.read(file.prefix(length), family: family) }
            for position in 0..<file.count {
                for value: UInt8 in [0x00, 0xFF, 0x7F] {
                    var damaged = file
                    damaged[position] = value
                    _ = LearnMakerNotes.read(damaged, family: family)
                }
            }
        }
        // Huge counts and offsets pointing outside the file.
        var om = SyntheticPhoto.OM()
        om.drive = Array(repeating: 0xFFFF, count: 40)
        XCTAssertNotNil(LearnMakerNotes.read(SyntheticPhoto.omJPEG(om), family: .omSystem))
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let random = Data((0..<Int.random(in: 0...400, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) })
            _ = LearnMakerNotes.read(Data([0xFF, 0xD8]) + random, family: .omSystem)
            _ = LearnMakerNotes.read(Data("II*\0".utf8) + random, family: .sony)
        }
    }

    func testExifReaderAddsMakerNotesOnlyForTheirCameras() {
        var om = LearnShot(camera: learnOM3)
        LearnExifReader.addMakerNotes(SyntheticPhoto.omJPEG(), to: &om)
        XCTAssertEqual(om.maker?.drive, .proCapture)
        var gr = LearnShot(camera: learnGR)
        LearnExifReader.addMakerNotes(SyntheticPhoto.omJPEG(), to: &gr)
        XCTAssertNil(gr.maker)
    }
}

// MARK: - Habits

final class LearnHabitTests: XCTestCase {
    func testZoomRangeFromLensNames() {
        XCTAssertEqual(LearnLensName.zoomRange("M.Zuiko Digital ED 100-400mm F5.0-6.3 IS")?.long, 400)
        XCTAssertEqual(LearnLensName.zoomRange("FE 24-105mm F4 G OSS")?.short, 24)
        XCTAssertEqual(LearnLensName.zoomRange("OLYMPUS M.12-40mm F2.8")?.long, 40)
        XCTAssertNil(LearnLensName.zoomRange("M.Zuiko Digital ED 60mm F2.8 Macro"))
        XCTAssertNil(LearnLensName.zoomRange("FE 50mm F1.2 GM"))
        XCTAssertNil(LearnLensName.zoomRange("Lens 2-3"), "no mm, no range")
        XCTAssertTrue(LearnLensName.isMacro("FE 90mm F2.8 Macro G OSS"))
    }

    func testISOStepsFollowTheSensor() {
        XCTAssertEqual(learnISOStep(fullFrame: 25600, crop: 2), 6400)
        XCTAssertEqual(learnISOStep(fullFrame: 25600, crop: 1), 25600)
        XCTAssertEqual(learnISOStep(fullFrame: 25600, crop: 1.53), 12800)
        XCTAssertEqual(learnISOStep(fullFrame: 3200, crop: 2), 800)
        XCTAssertNil(learnISOStep(fullFrame: 3200, crop: nil))
    }

    func testFullFrameEquivalentISO() {
        var shot = LearnShot(camera: learnOM)
        shot.iso = 1600
        XCTAssertEqual(shot.fullFrameEquivalentISO ?? 0, 6400, accuracy: 0.01)
        shot.focalLength = 50
        shot.focalLength35 = 100
        XCTAssertEqual(shot.fullFrameEquivalentISO ?? 0, 6400, accuracy: 0.01)
        let phone = LearnShot(camera: learnPhone)
        XCTAssertNil(phone.fullFrameEquivalentISO, "unknown sensor: no guess")
    }

    func testHabitCountsMergeAndSurviveSaving() throws {
        let profile = learnProfile(10, camera: learnOM) { i, s in
            s.date = spacedDate(i)
            s.iso = 6400
            maker(&s) { $0.stabilisation = false }
        }
        XCTAssertEqual(profile[habit: .photos], 10)
        XCTAssertEqual(profile[habit: .sensorHighISO], 10)
        XCTAssertEqual(profile.named("h.iso=6400"), 10)
        let day = try XCTUnwrap(profile.days?.values.first)
        XCTAssertEqual(day[LearnHabit.photos.key], 10)
        XCTAssertEqual(day[LearnCount.withISO.rawValue], 10, "the day keeps the profile's own counts too")
        XCTAssertNil(day["h.iso=6400"], "exact ISO values stay out of the days")
        let saved = try JSONEncoder().encode(profile)
        let loaded = try JSONDecoder().decode(LearnCameraProfile.self, from: saved)
        XCTAssertEqual(loaded[habit: .sensorHighISO], 10)
    }
}

// MARK: - Engine: recent photos, retirement, caps, dismissal

final class LearnTipEngineTests: XCTestCase {
    private let day = 86_400.0
    private let start = Date(timeIntervalSince1970: 1_780_000_000)

    /// Long-lens photos: `oldBlur` of 100 blurred long ago, `newBlur` of `newCount` blurred in the last weeks.
    private func profile(oldBlur: Int, newBlur: Int, newCount: Int = 100) -> LearnCameraProfile {
        learnProfile(100 + newCount, camera: learnOM) { i, s in
            let recent = i >= 100
            let index = recent ? i - 100 : i
            s.date = start.addingTimeInterval(recent ? 200 * day + Double(index) * 600 : Double(index) * 600)
            s.focalLength35 = 400
            s.exposureTime = 1.0 / 200
            analysed(&s) { $0.blurred = index < (recent ? newBlur : oldBlur) }
        }
    }

    func testTipSpeaksAboutRecentPhotos() throws {
        let judged = LearnTipEngine.judge(profile(oldBlur: 10, newBlur: 50))
        let tip = try XCTUnwrap(judged.tips.first { $0.ruleID == "motion.longLensSlow" })
        XCTAssertTrue(tip.finding.hasPrefix("50 of 100 photos"), tip.finding)
        XCTAssertNotNil(tip.since)
        XCTAssertTrue(tip.basis.contains(" since "), tip.basis)
        XCTAssertTrue(tip.check.contains("fewer than 1 in 4"), tip.check)
    }

    func testTipRetiresWhenThePatternIsGone() throws {
        let judged = LearnTipEngine.judge(profile(oldBlur: 60, newBlur: 5))
        XCTAssertNil(judged.tips.first { $0.ruleID == "motion.longLensSlow" })
        XCTAssertNotNil(judged.retired.first { $0.ruleID == "motion.longLensSlow" }, "old photos showed it: improved")
        let set = LearnTipEngine.evaluate(LearnProfile(cameras: [profile(oldBlur: 60, newBlur: 5)]))
        XCTAssertNotNil(set.retired.first { $0.ruleID == "motion.longLensSlow" })
    }

    func testTooFewRecentPhotosFallBackToAllPhotos() throws {
        // Only 10 recent photos: below the rule's minimum, so all 110 are judged.
        let judged = LearnTipEngine.judge(profile(oldBlur: 60, newBlur: 0, newCount: 10))
        let tip = try XCTUnwrap(judged.tips.first { $0.ruleID == "motion.longLensSlow" })
        XCTAssertNil(tip.since)
        XCTAssertEqual(tip.sampleSize, 110)
    }

    private func tip(_ id: String, _ kind: LearnTipKind = .problem, camera: LearnCamera = learnOM, strength: Double = 0.5) -> LearnTip {
        LearnTip(ruleID: id, camera: camera, topic: .motion, kind: kind, title: id, finding: "f", basis: "b", why: "w",
                 tryThis: "t", manualSearch: nil, evidence: [], chart: nil, examples: [], sampleSize: 100, metric: 0.4,
                 strength: strength)
    }

    func testCapsHowManyTipsShow() {
        let many = (0..<12).map { tip("r\($0)", strength: Double($0) / 20) }
            + (0..<12).map { tip("g\($0)", camera: learnGR, strength: Double($0) / 20) }
            + (0..<6).map { tip("w\($0)", .goingWell) }
        let (kept, held) = LearnTipEngine.cap(LearnTipEngine.order(many), groups: [:])
        let work = kept.filter { $0.kind != .goingWell }
        XCTAssertEqual(work.count, LearnTipEngine.maxToWorkOn)
        XCTAssertLessThanOrEqual(work.filter { $0.camera == learnOM }.count, LearnTipEngine.maxPerCamera)
        XCTAssertEqual(kept.filter { $0.kind == .goingWell }.count, LearnTipEngine.maxGoingWell)
        XCTAssertEqual(kept.count + held.count, many.count, "nothing is lost, only held back")
    }

    func testOneTipPerGroupPerCamera() {
        let tips = [tip("a", strength: 0.9), tip("b", strength: 0.5), tip("b", camera: learnGR, strength: 0.4)]
        let (kept, held) = LearnTipEngine.cap(LearnTipEngine.order(tips), groups: ["a": "blur", "b": "blur"])
        XCTAssertEqual(kept.map(\.id), [LearnTip.id(rule: "a", camera: learnOM.key), LearnTip.id(rule: "b", camera: learnGR.key)])
        XCTAssertEqual(held.map(\.ruleID), ["b"])
    }

    func testOverlappingRulesShowOnce() {
        // Long-lens blur and hand-held blur on the same photos: one blur tip shows.
        let blurry = learnProfile(120, camera: learnOM) { i, s in
            s.focalLength35 = 400; s.exposureTime = 1.0 / 200; analysed(&s) { $0.blurred = i % 2 == 0 }
        }
        let set = LearnTipEngine.evaluate(LearnProfile(cameras: [blurry]))
        let blurRules = Set(LearnRules.all.filter { $0.group == "blur" }.map(\.id))
        XCTAssertEqual(set.tips.filter { blurRules.contains($0.ruleID) }.count, 1)
        XCTAssertFalse(set.held.filter { blurRules.contains($0.ruleID) }.isEmpty)
    }

    func testDismissalWaitsBeforeAnyReturn() {
        let shown = tip("x")
        var worse = shown
        worse.metric = 0.9
        let now = Date()
        let gotIt = LearnFeedback(verdict: .gotIt, metric: 0.4, sample: 100, date: now.addingTimeInterval(-5 * day))
        XCTAssertFalse(gotIt.allowsReturn(of: worse, now: now), "quiet days: not even a big change brings it back")
        XCTAssertTrue(gotIt.allowsReturn(of: worse, now: now.addingTimeInterval(20 * day)))
        XCTAssertFalse(gotIt.allowsReturn(of: shown, now: now.addingTimeInterval(20 * day)), "same numbers stay hidden")
        XCTAssertTrue(gotIt.allowsReturn(of: shown, now: now.addingTimeInterval(130 * day)), "still there after four months")
        var better = shown
        better.metric = 0.1
        XCTAssertFalse(gotIt.allowsReturn(of: better, now: now.addingTimeInterval(40 * day)), "a problem that improved stays away")
        let notUseful = LearnFeedback(verdict: .notUseful, metric: 0.4, sample: 100, date: now)
        XCTAssertFalse(notUseful.allowsReturn(of: worse, now: now.addingTimeInterval(60 * day)))
        XCTAssertTrue(notUseful.allowsReturn(of: worse, now: now.addingTimeInterval(100 * day)))
        XCTAssertTrue(notUseful.allowsReturn(of: shown, now: now.addingTimeInterval(400 * day)))
    }

    func testEvaluateUsesTheClock() throws {
        let blurry = learnProfile(100, camera: learnOM) { i, s in
            s.focalLength35 = 400; s.exposureTime = 1.0 / 200; analysed(&s) { $0.blurred = i < 40 }
        }
        let profile = LearnProfile(cameras: [blurry])
        let id = LearnTip.id(rule: "motion.longLensSlow", camera: learnOM.key)
        let answered = Date(timeIntervalSince1970: 1_790_000_000)
        let feedback = [id: LearnFeedback(verdict: .gotIt, metric: 0.4, sample: 100, date: answered)]
        XCTAssertNil(LearnTipEngine.evaluate(profile, feedback: feedback, now: answered.addingTimeInterval(day)).tips.first { $0.id == id })
        XCTAssertNotNil(LearnTipEngine.evaluate(profile, feedback: feedback, now: answered.addingTimeInterval(200 * day)).tips.first { $0.id == id })
    }
}

// MARK: - Rules and guides

final class LearnRuleGuideTests: XCTestCase {
    func testEverySetupARuleNamesExists() {
        let library = CameraGuideLibrary.shared
        XCTAssertFalse(library.guides.isEmpty, "the guides are bundled")
        for rule in LearnRules.all {
            for (guideID, situationID) in rule.setups {
                let guide = library.guide(id: guideID)
                XCTAssertNotNil(guide, "\(rule.id): no guide \(guideID)")
                XCTAssertNotNil(guide?.situation(situationID), "\(rule.id): no setup \(situationID) in \(guideID)")
            }
            for guideID in rule.guides ?? [] {
                XCTAssertNotNil(library.guide(id: guideID), "\(rule.id): no guide \(guideID)")
            }
        }
    }

    func testTestCamerasMatchTheirGuides() {
        XCTAssertEqual(LearnRule.guideID(for: learnOM3), "om-3")
        XCTAssertEqual(LearnRule.guideID(for: learnA7CR), "a7cr")
        XCTAssertEqual(LearnRule.guideID(for: learnOsmo), "osmo-action-6")
        XCTAssertEqual(LearnRule.guideID(for: learnGRIV), "gr-iv")
        XCTAssertNil(LearnRule.guideID(for: learnOM))
    }

    func testTipOpensTheRuleSetupWhenNoSituationListsIt() throws {
        let profile = learnProfile(140, camera: learnOM3) { _, s in maker(&s) { $0.drive = .proCapture }; s.decision = .reject }
        let tip = try XCTUnwrap(LearnTipEngine.tips(for: profile).first { $0.ruleID == "features.proCaptureKeepers" })
        let match = try XCTUnwrap(LearnTipSetup.match(for: tip))
        XCTAssertEqual(match.guide.id, "om-3")
        XCTAssertEqual(match.situation.id, "take-offs")
    }

    func testEveryTipSaysWhatToTryAndHowItWillKnow() throws {
        for rule in LearnRules.all where rule.kind != .goingWell {
            XCTAssertFalse(rule.check.isEmpty, "\(rule.id): say how the app will know it improved")
        }
        XCTAssertGreaterThanOrEqual(LearnRules.all.count, 90)
    }

    func testHighISOThresholdFollowsSensorSize() {
        // ISO 6400 is very high on Micro Four Thirds but not on full frame.
        let m43 = learnProfile(140, camera: learnOM) { _, s in s.iso = 6400 }
        XCTAssertNotNil(LearnTipEngine.tips(for: m43).first { $0.ruleID == "exposure.highISOForSensor" })
        let fullFrame = learnProfile(140, camera: learnA7CR) { _, s in s.iso = 6400 }
        XCTAssertNil(LearnTipEngine.tips(for: fullFrame).first { $0.ruleID == "exposure.highISOForSensor" })
    }

    func testShutterNeededGrowsWithFocalLength() {
        // 1/500 s is enough for an animal at 100 mm equivalent, not at 400 mm.
        let short = learnProfile(100, camera: learnOM) { i, s in
            s.focalLength35 = 100; s.exposureTime = 1.0 / 500; analysed(&s) { $0.animal = true; $0.blurred = i % 10 == 0 }
        }
        XCTAssertEqual(short[habit: .animalSlowForFocal], 0)
        let long = learnProfile(100, camera: learnOM) { _, s in
            s.focalLength35 = 400; s.exposureTime = 1.0 / 500; analysed(&s) { $0.animal = true }
        }
        XCTAssertEqual(long[habit: .animalSlowForFocal], 100)
    }

    func testElectronicShutterKnowsTheA7CRLimit() {
        let sony = learnProfile(120, camera: learnA7CR) { i, s in s.exposureTime = i < 15 ? 1.0 / 4000 : 1.0 / 500 }
        let tip = LearnTipEngine.tips(for: sony).first { $0.ruleID == "features.electronicShutter" }
        XCTAssertNotNil(tip)
        XCTAssertTrue(tip?.finding.contains("1/4000 s") ?? false)
        let om = learnProfile(120, camera: learnOM) { i, s in s.exposureTime = i < 15 ? 1.0 / 4000 : 1.0 / 500 }
        XCTAssertNil(LearnTipEngine.tips(for: om).first { $0.ruleID == "features.electronicShutter" }, "1/4000 s is not the OM limit")
    }
}
