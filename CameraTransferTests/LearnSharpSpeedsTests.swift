import XCTest
@testable import CameraTransfer

// Learn: sharp shutter speeds. Counting synthetic shots into the profile's counts, the safe-speed rule,
// filters, the lens cap and the wording. All data is synthetic.

private let testCamera = LearnCamera(key: "TEST|BODY-1", name: "Test Body", family: .other)

private func shot(exposure: Double?, focal35: Double? = 50, lens: String? = "Test 50mm", blurred: Bool = false,
                  animal: Bool = false, analysed: Bool = true, camera: LearnCamera = testCamera) -> LearnShot {
    var shot = LearnShot(camera: camera)
    shot.exposureTime = exposure
    shot.focalLength35 = focal35
    shot.focalLength = focal35
    shot.lens = lens
    if analysed {
        var cull = LearnCullSignals()
        cull.blurred = blurred
        cull.animal = animal
        shot.cull = cull
    }
    return shot
}

/// A profile from `shots`, through the profile builder and the counter (as the scanner does).
private func profile(_ shots: [(LearnShot, Bool?)]) -> LearnProfile {
    var builder = LearnProfileBuilder()
    var counter = LearnSharpSpeedCounter()
    for (shot, stabilisation) in shots {
        builder.add(shot)
        counter.add(shot, stabilisation: stabilisation)
    }
    var profile = builder.finish(updated: nil)
    counter.merge(into: &profile)
    return profile
}

/// `count` shots at `exposure`, the first `blurred` of them blurred.
private func shots(_ count: Int, exposure: Double, blurred: Int, animal: Bool = false, stabilisation: Bool? = nil,
                   focal35: Double = 50, lens: String? = "Test 50mm") -> [(LearnShot, Bool?)] {
    (0..<count).map { (shot(exposure: exposure, focal35: focal35, lens: lens, blurred: $0 < blurred, animal: animal), stabilisation) }
}

private func band(_ index: Int, _ analyzed: Int, _ blurred: Int) -> LearnSharpSpeedBand {
    LearnSharpSpeedBand(index: index, analyzed: analyzed, blurred: blurred)
}

final class LearnSharpSpeedCounterTests: XCTestCase {
    func testDeltaCountsFocalAndLensKeys() {
        let delta = LearnSharpSpeedCounter.delta(for: shot(exposure: 1.0 / 250, focal35: 400, lens: "Test 100-400mm",
                                                           blurred: true, animal: true), stabilisation: true)
        XCTAssertEqual(delta, [
            "ss.f.6.4.an.on.a": 1, "ss.f.6.4.an.on.b": 1,
            "ss.l.4.an.a.Test 100-400mm": 1, "ss.l.4.an.b.Test 100-400mm": 1
        ])
    }

    func testSharpStillShotWithoutStabilisationOrLens() {
        let delta = LearnSharpSpeedCounter.delta(for: shot(exposure: 1.0 / 1000, focal35: 28, lens: nil))
        XCTAssertEqual(delta, ["ss.f.1.2.st.na.a": 1])
    }

    func testNothingCountedWithoutAnalysisOrShutter() {
        XCTAssertTrue(LearnSharpSpeedCounter.delta(for: shot(exposure: 1.0 / 250, analysed: false)).isEmpty)
        XCTAssertTrue(LearnSharpSpeedCounter.delta(for: shot(exposure: nil)).isEmpty)
        XCTAssertTrue(LearnSharpSpeedCounter.delta(for: shot(exposure: 0)).isEmpty)
    }

    func testKeysParseBack() {
        XCTAssertEqual(LearnSharpSpeedKey.parse("ss.f.6.4.an.off.b"),
                       .focal(band: 6, speed: 4, subject: .animal, stabilisation: .off, blurred: true))
        XCTAssertEqual(LearnSharpSpeedKey.parse(LearnSharpSpeedKey.lens("Test 1.4x 300mm", speed: 3, subject: .still, blurred: false)),
                       .lens(name: "Test 1.4x 300mm", speed: 3, subject: .still, blurred: false))
        XCTAssertNil(LearnSharpSpeedKey.parse("h.photos"))
        XCTAssertNil(LearnSharpSpeedKey.parse("ss.f.6.4.xx.on.a"))
        XCTAssertNil(LearnSharpSpeedKey.parse("ss.l.4.an.a."))
    }

    func testMergeAddsIntoTheMatchingCameraAndSurvivesProfileMerge() {
        let first = profile(shots(10, exposure: 1.0 / 500, blurred: 1))
        let second = profile(shots(10, exposure: 1.0 / 500, blurred: 3))
        let merged = first.merged(with: second)
        let camera = try? XCTUnwrap(merged.camera(testCamera.key))
        XCTAssertEqual(camera?.counts["ss.f.2.3.st.na.a"], 20)
        XCTAssertEqual(camera?.counts["ss.f.2.3.st.na.b"], 4)
        XCTAssertEqual(camera?.photos, 20)
    }

    func testLensCapLeavesOutNewLensesOnly() {
        var camera = LearnCameraProfile(camera: testCamera)
        for index in 0..<LearnSharpSpeedCounter.maxLenses {
            camera.counts[LearnSharpSpeedKey.lens("Lens \(index)", speed: 3, subject: .still, blurred: false)] = 1
        }
        let delta = [
            LearnSharpSpeedKey.lens("Lens 0", speed: 3, subject: .still, blurred: false): 2,
            LearnSharpSpeedKey.lens("Lens New", speed: 3, subject: .still, blurred: false): 5,
            "ss.f.2.3.st.na.a": 7
        ]
        LearnSharpSpeedCounter.merge(delta, into: &camera)
        XCTAssertEqual(camera.counts[LearnSharpSpeedKey.lens("Lens 0", speed: 3, subject: .still, blurred: false)], 3)
        XCTAssertNil(camera.counts[LearnSharpSpeedKey.lens("Lens New", speed: 3, subject: .still, blurred: false)])
        XCTAssertEqual(camera.counts["ss.f.2.3.st.na.a"], 7)
    }
}

final class LearnSharpSpeedsTests: XCTestCase {
    func testSafeSpeedIsTheSlowestPassingBandOfTheRun() {
        let bands = [band(2, 20, 1), band(3, 20, 2), band(4, 20, 3), band(5, 5, 5), band(6, 20, 10), band(7, 20, 0)]
        XCTAssertEqual(LearnSharpSpeeds.safeSpeed(bands), .safe(band: 4))
    }

    func testBandsWithTooFewPhotosDoNotEndTheRun() {
        let bands = [band(2, 20, 1), band(3, 4, 4), band(4, 20, 2)]
        XCTAssertEqual(LearnSharpSpeeds.safeSpeed(bands), .safe(band: 4))
    }

    func testLeadingFailingBandIsSkipped() {
        let bands = [band(0, 15, 8), band(1, 20, 2), band(2, 20, 1)]
        XCTAssertEqual(LearnSharpSpeeds.safeSpeed(bands), .safe(band: 2))
    }

    func testNotEnoughPhotosAndNoneSafe() {
        XCTAssertEqual(LearnSharpSpeeds.safeSpeed([band(3, 25, 0)]), .notEnoughPhotos(have: 25, need: 30))
        XCTAssertEqual(LearnSharpSpeeds.safeSpeed([band(3, 9, 0), band(4, 9, 0), band(5, 9, 0), band(6, 9, 0)]),
                       .notEnoughPhotos(have: 36, need: 30))
        XCTAssertEqual(LearnSharpSpeeds.safeSpeed([band(3, 20, 10), band(4, 20, 12)]), .noneSafe)
    }

    func testEightyPercentPasses() {
        XCTAssertTrue(band(3, 10, 2).passes)
        XCTAssertFalse(band(3, 10, 3).passes)
        XCTAssertFalse(band(3, 9, 0).passes)
    }

    func testReportFromProfile() throws {
        let made = profile(shots(20, exposure: 1.0 / 500, blurred: 0)
                           + shots(20, exposure: 1.0 / 125, blurred: 2)
                           + shots(20, exposure: 1.0 / 30, blurred: 10, animal: true))
        let cameras = LearnSharpSpeeds.report(made)
        XCTAssertEqual(cameras.count, 1)
        let camera = try XCTUnwrap(cameras.first)
        XCTAssertEqual(camera.cameraName, "Test Body")
        XCTAssertEqual(camera.analyzed, 60)
        XCTAssertTrue(camera.hasAnimals && camera.hasStill && camera.hasLenses)
        XCTAssertFalse(camera.hasStabilisationSplit)
        let row = try XCTUnwrap(camera.rows.first)
        XCTAssertEqual(row.title, "36–50 mm")
        XCTAssertEqual(row.bands.map(\.index), [3, 4, 5, 6, 7])
        XCTAssertEqual(row.bands.map(\.analyzed), [20, 0, 20, 0, 20])
        XCTAssertEqual(row.verdict, .safe(band: 5))
        XCTAssertEqual(LearnSharpSpeeds.verdictText(row.verdict), "Your safe handheld speed: 1/125 s or faster.")
    }

    func testSubjectAndStabilisationFilters() throws {
        let made = profile(shots(20, exposure: 1.0 / 125, blurred: 2, stabilisation: true)
                           + shots(20, exposure: 1.0 / 30, blurred: 10, animal: true, stabilisation: false))
        let camera = try XCTUnwrap(made.camera(testCamera.key))
        XCTAssertTrue(try XCTUnwrap(LearnSharpSpeeds.report(made).first).hasStabilisationSplit)
        let animals = LearnSharpSpeeds.rows(camera: camera, filter: LearnSharpSpeedFilter(subject: .animals))
        XCTAssertEqual(animals.first?.bands.map(\.index), [7])
        let still = LearnSharpSpeeds.rows(camera: camera, filter: LearnSharpSpeedFilter(subject: .still))
        XCTAssertEqual(still.first?.bands.map(\.index), [5])
        let off = LearnSharpSpeeds.rows(camera: camera, filter: LearnSharpSpeedFilter(stabilisation: .off))
        XCTAssertEqual(off.first?.analyzed, 20)
        XCTAssertEqual(off.first?.blurred, 10)
    }

    func testLensRowsMostPhotosFirst() throws {
        let made = profile(shots(10, exposure: 1.0 / 500, blurred: 0, focal35: 600, lens: "Test 150-600mm")
                           + shots(30, exposure: 1.0 / 500, blurred: 0, lens: "Test 50mm"))
        let camera = try XCTUnwrap(made.camera(testCamera.key))
        let rows = LearnSharpSpeeds.rows(camera: camera, filter: LearnSharpSpeedFilter(grouping: .lens))
        XCTAssertEqual(rows.map(\.title), ["Test 50mm", "Test 150-600mm"])
        XCTAssertNil(rows.first?.subtitle)
        let focal = LearnSharpSpeeds.rows(camera: camera, filter: LearnSharpSpeedFilter())
        XCTAssertEqual(focal.map(\.title), ["36–50 mm", "300–599 mm"])
    }

    func testWording() {
        XCTAssertEqual(LearnSharpSpeeds.bandLabel(0), "1/4000 or faster")
        XCTAssertEqual(LearnSharpSpeeds.bandLabel(4), "1/250 s")
        XCTAssertEqual(LearnSharpSpeeds.bandLabel(9), "1/2 s")
        XCTAssertEqual(LearnSharpSpeeds.bandLabel(10), "Slower than 1/2 s")
        XCTAssertEqual(LearnSharpSpeeds.verdictText(.safe(band: 10)), "Your safe handheld speed: sharp even slower than 1/2 s.")
        XCTAssertEqual(LearnSharpSpeeds.verdictText(.notEnoughPhotos(have: 12, need: 30)), "Not enough photos yet: 12 of 30 checked by Cull.")
        XCTAssertEqual(LearnSharpSpeeds.bandValue(band(3, 50, 8)), "42 of 50 sharp (84%)")
        XCTAssertEqual(LearnSharpSpeeds.speedText(2), "2")
    }

    func testAccessibilityTextReadsEveryBand() {
        let row = LearnSharpSpeedRow(id: "x", title: "36–50 mm", subtitle: nil,
                                     bands: [band(5, 20, 2), band(6, 0, 0), band(7, 5, 1)], verdict: .notEnoughPhotos(have: 25, need: 30))
        let text = LearnSharpSpeeds.accessibilityText(row)
        XCTAssertTrue(text.contains("1/125 second: 18 of 20 sharp, 90 percent."), text)
        XCTAssertTrue(text.contains("1/30 second: 4 of 5 sharp, 80 percent, too few photos to count."), text)
        XCTAssertFalse(text.contains("1/60"), text)
    }

    func testHeadline() {
        XCTAssertEqual(LearnSharpSpeeds.headline(LearnProfile()), "How often each shutter speed came out sharp, per lens")
        let made = profile(shots(20, exposure: 1.0 / 500, blurred: 0) + shots(20, exposure: 1.0 / 125, blurred: 2))
        XCTAssertEqual(LearnSharpSpeeds.headline(made), "Sharp handheld down to 1/125 s at 36–50 mm")
    }
}
