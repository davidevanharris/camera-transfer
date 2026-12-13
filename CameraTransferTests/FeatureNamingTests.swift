import XCTest
@testable import CameraTransfer

/// Rename templates and album rules.
final class FeatureNamingTests: XCTestCase {
    /// 2026-05-01 14:30:05 camera clock.
    private let t0 = Date(timeIntervalSince1970: 1_777_645_805)

    private func item(_ path: String, offset: TimeInterval = 0, model: String? = "OM-3", size: Int64 = 10) -> ImportItem {
        let name = (path as NSString).lastPathComponent
        return ImportItem(id: path, filename: name, relativePath: path, kind: ImportMediaKind.classify(name) ?? .photo, size: size,
                          captureDate: t0.addingTimeInterval(offset), cameraModelName: model)
    }

    // MARK: Rename templates

    func testParsingAndTokens() throws {
        let template = try RenameTemplate("{yyyy}{mm}{dd}_{camera}_{original}-{counter:4}")
        XCTAssertEqual(template.tokens, [.yyyy, .mm, .dd, .camera, .original, .counter])
        XCTAssertEqual(template.warnings, [])
        let context = RenameContext(captureDate: t0, cameraName: "OM-3", originalFilename: "P5010001.ORF", counter: 7)
        XCTAssertEqual(template.filename(for: context), "20260501_OM-3_P5010001-0007.orf")
        XCTAssertEqual(try RenameTemplate("{date} {time}").stem(for: context), "2026-05-01 143005")
        XCTAssertEqual(try RenameTemplate("{DATE}").stem(for: context), "2026-05-01", "token names are case-insensitive")
        XCTAssertEqual(try RenameTemplate("{counter}").stem(for: context), "7")
    }

    func testValidationErrors() {
        XCTAssertThrowsError(try RenameTemplate("   ")) { XCTAssertEqual($0 as? RenameTemplateError, .empty) }
        XCTAssertThrowsError(try RenameTemplate("{nope}")) { XCTAssertEqual($0 as? RenameTemplateError, .unknownToken("nope")) }
        XCTAssertThrowsError(try RenameTemplate("{date")) { XCTAssertEqual($0 as? RenameTemplateError, .unclosedBrace) }
        XCTAssertThrowsError(try RenameTemplate("date}")) { XCTAssertEqual($0 as? RenameTemplateError, .strayClosingBrace) }
        XCTAssertThrowsError(try RenameTemplate("{{date}}")) { XCTAssertEqual($0 as? RenameTemplateError, .unclosedBrace) }
        XCTAssertThrowsError(try RenameTemplate("{counter:0}")) { XCTAssertEqual($0 as? RenameTemplateError, .badCounterWidth("0")) }
        XCTAssertThrowsError(try RenameTemplate("{counter:x}")) { XCTAssertEqual($0 as? RenameTemplateError, .badCounterWidth("x")) }
        XCTAssertThrowsError(try RenameTemplate("{date:4}")) { XCTAssertEqual($0 as? RenameTemplateError, .unknownToken("date:4")) }
    }

    func testWarningsAndCleaning() throws {
        let template = try RenameTemplate("{date}: trip/{time}")
        XCTAssertEqual(template.warnings, [.mayCollide, .illegalCharactersReplaced])
        let context = RenameContext(captureDate: t0, cameraName: nil, originalFilename: "X.JPG", counter: 1)
        XCTAssertEqual(template.filename(for: context), "2026-05-01_ trip_143005.jpg")
        XCTAssertEqual(try RenameTemplate("{camera}").stem(for: context), "camera")
        let undated = RenameContext(captureDate: nil, cameraName: "GR IV", originalFilename: "R0000001.DNG", counter: 1)
        XCTAssertEqual(try RenameTemplate("{date}_{original}").filename(for: undated), "nodate_R0000001.dng")
        XCTAssertEqual(try RenameTemplate("...").filename(for: undated), "photo.dng")
    }

    func testPreview() {
        XCTAssertEqual(RenameTemplate.default.preview(), "20260501_P5010001.orf")
    }

    func testPlanKeepsPairsTogetherAndAvoidsCollisions() throws {
        let items = [
            item("DCIM/100OMSYS/P5010002.JPG", offset: 60),
            item("DCIM/100OMSYS/P5010001.ORF"),
            item("DCIM/100OMSYS/P5010001.JPG"),
            item("DCIM/100OMSYS/P5010002.ORF", offset: 60)
        ]
        let plan = RenamePlanner.plan(items, template: try RenameTemplate("{date}_{counter:3}"))
        let names = Dictionary(uniqueKeysWithValues: plan.map { ($0.itemID, $0.newFilename) })
        XCTAssertEqual(names["DCIM/100OMSYS/P5010001.JPG"], "2026-05-01_001.jpg")
        XCTAssertEqual(names["DCIM/100OMSYS/P5010001.ORF"], "2026-05-01_001.orf")
        XCTAssertEqual(names["DCIM/100OMSYS/P5010002.JPG"], "2026-05-01_002.jpg")
        XCTAssertEqual(names["DCIM/100OMSYS/P5010002.ORF"], "2026-05-01_002.orf")

        // Without a counter every shot collides; the whole shot gets the same suffix.
        let colliding = RenamePlanner.plan(items, template: try RenameTemplate("{date}"), existingNames: ["2026-05-01.JPG"])
        let byID = Dictionary(uniqueKeysWithValues: colliding.map { ($0.itemID, $0.newFilename) })
        XCTAssertEqual(byID["DCIM/100OMSYS/P5010001.JPG"], "2026-05-01-2.jpg")
        XCTAssertEqual(byID["DCIM/100OMSYS/P5010001.ORF"], "2026-05-01-2.orf")
        XCTAssertEqual(byID["DCIM/100OMSYS/P5010002.JPG"], "2026-05-01-3.jpg")
        XCTAssertEqual(byID["DCIM/100OMSYS/P5010002.ORF"], "2026-05-01-3.orf")
        XCTAssertEqual(Set(colliding.map { $0.newFilename.uppercased() }).count, 4)
    }

    func testPlanSameStemInDifferentFoldersAndCaseVariants() throws {
        let items = [item("DCIM/100OMSYS/P1.JPG"), item("DCIM/101OMSYS/P1.JPG", offset: 1),
                     item("DCIM/100OMSYS/p1.jpg", offset: 2)]
        let plan = RenamePlanner.plan(items, template: try RenameTemplate("{original}"))
        XCTAssertEqual(plan.count, 3)
        XCTAssertEqual(Set(plan.map { $0.newFilename.uppercased() }).count, 3, plan.map(\.newFilename).description)
    }

    func testCameraTokenUsesShortNames() {
        var ricoh = item("DCIM/R0000001.DNG", model: "RICOH GR IV")
        XCTAssertEqual(RenameContext(item: ricoh, counter: 1).cameraName, "GR IV")
        ricoh.cameraModelName = "Some Other Cam"
        XCTAssertEqual(RenameContext(item: ricoh, counter: 1).cameraName, "Some Other Cam")
    }

    // MARK: Albums

    private func candidate(_ id: String, hours: Double, camera: String? = "OM-3") -> AlbumCandidate {
        AlbumCandidate(id: id, captureDate: t0.addingTimeInterval(hours * 3600), cameraName: camera)
    }

    func testTripsSplitOnGap() {
        let candidates = [candidate("a", hours: 0), candidate("b", hours: 5), candidate("c", hours: 30),
                          candidate("d", hours: 100), candidate("e", hours: 101), candidate("x", hours: 0, camera: nil)]
        let plans = AlbumPlanner.plan(candidates, rule: AlbumRule(grouping: .trip(gap: 26 * 3600), prefix: "Trip"))
        XCTAssertEqual(plans.map(\.name), ["Trip 2026-05-01 to 2026-05-02", "Trip 2026-05-05"])
        XCTAssertEqual(plans.map(\.memberIDs), [["a", "x", "b", "c"], ["d", "e"]])
    }

    func testDaysSplitByCameraAndUndated() {
        let candidates = [candidate("a", hours: 0), candidate("b", hours: 1, camera: "GR IV"), candidate("c", hours: 2),
                          candidate("d", hours: 24), AlbumCandidate(id: "u", captureDate: nil, cameraName: "OM-3")]
        let plans = AlbumPlanner.plan(candidates, rule: AlbumRule(grouping: .day, splitByCamera: true))
        XCTAssertEqual(plans.map(\.name), ["2026-05-01 · OM-3", "2026-05-01 · GR IV", "2026-05-02 · OM-3", "Undated"])
        XCTAssertEqual(plans.map(\.memberIDs), [["a", "c"], ["b"], ["d"], ["u"]])
        let noUndated = AlbumPlanner.plan(candidates, rule: AlbumRule(grouping: .day, undatedAlbumName: nil))
        XCTAssertFalse(noUndated.contains { $0.memberIDs.contains("u") })
    }

    func testPerCameraAndDuplicateNames() {
        let candidates = [candidate("a", hours: 0), candidate("b", hours: 1, camera: nil), candidate("c", hours: 2, camera: "  ")]
        let plans = AlbumPlanner.plan(candidates, rule: AlbumRule(grouping: .camera))
        XCTAssertEqual(plans.map(\.name), ["OM-3", "Other camera"])
        XCTAssertEqual(plans[1].memberIDs, ["b", "c"])

        // Two trips on the same day get distinct names.
        let sameDay = [candidate("a", hours: 0), candidate("b", hours: 5)]
        let trips = AlbumPlanner.plan(sameDay, rule: AlbumRule(grouping: .trip(gap: 3600)))
        XCTAssertEqual(trips.map(\.name), ["2026-05-01", "2026-05-01 (2)"])
        XCTAssertEqual(AlbumPlanner.plan([], rule: AlbumRule(grouping: .day)), [])
    }
}
