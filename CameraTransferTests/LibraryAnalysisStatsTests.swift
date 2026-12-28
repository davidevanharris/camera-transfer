import XCTest
import ImageIO
@testable import CameraTransfer

// Library Analysis numbers: focal-length buckets and 35 mm equivalence, the three counting modes (all photos,
// bursts counted once, favorites only), ranked cameras and lenses with names grouped, and the sentences.

private var nextID = 0

private func photo(_ make: String?, _ model: String?, lens: String? = nil, focal: Double? = nil, focal35: Double? = nil,
                   crop: Double? = nil, time: Double, favorite: Bool = false, burst: String? = nil,
                   state: LAExifState = .read, screenshot: Bool = false, fNumber: Double? = nil, iso: Int? = nil) -> LARecord {
    nextID += 1
    var stub = LAAssetStub(id: "r\(nextID)", modified: 1, created: time, favorite: favorite, burstID: burst)
    if screenshot { stub.subtypes = [.screenshot] }
    var record = LARecord(stub: stub)
    record.exifState = state
    if state == .read {
        record.exif = LAExif(make: make, model: model, lens: lens, focalLength: focal, focalLength35: focal35, fNumber: fNumber,
                             iso: iso, hour: 10, cropFactor: crop)
    }
    return record
}

/// Rows in the store's order (camera, then time).
private func build(_ records: [LARecord]) -> LAStats {
    let ordered = records.sorted { lhs, rhs in
        let l = (lhs.exif.make ?? "", lhs.exif.model ?? "", lhs.stub.created ?? 0)
        let r = (rhs.exif.make ?? "", rhs.exif.model ?? "", rhs.stub.created ?? 0)
        return l < r
    }
    return LAStatsBuilder.build(calendar: LATestCalendar.utc) { body in ordered.forEach(body) }
}

final class LibraryAnalysisStatsTests: XCTestCase {
    let t0 = 1_750_000_000.0

    // MARK: Focal lengths

    func testBuckets() {
        XCTAssertEqual(LAFocalBucket.of(14), .ultraWide)
        XCTAssertEqual(LAFocalBucket.of(19.9), .ultraWide)
        XCTAssertEqual(LAFocalBucket.of(24), .mm24)
        XCTAssertEqual(LAFocalBucket.of(28), .mm28)
        XCTAssertEqual(LAFocalBucket.of(35), .mm35)
        XCTAssertEqual(LAFocalBucket.of(50), .mm50)
        XCTAssertEqual(LAFocalBucket.of(85), .mm85)
        XCTAssertEqual(LAFocalBucket.of(135), .mm135)
        XCTAssertEqual(LAFocalBucket.of(200), .mm200)
        XCTAssertEqual(LAFocalBucket.of(300), .mm300)
        XCTAssertEqual(LAFocalBucket.of(400), .mm400)
        XCTAssertEqual(LAFocalBucket.of(1200), .mm400)
        XCTAssertNil(LAFocalBucket.of(0))
        XCTAssertNil(LAFocalBucket.of(.nan))
    }

    func testEquivalentFocalLength() {
        // As written.
        XCTAssertEqual(LAStatsBuilder.equivalentFocal(LAExif(focalLength: 150, focalLength35: 300), cameraCrop: nil), 300)
        // From the photo's own crop factor (Micro Four Thirds: 2x).
        XCTAssertEqual(LAStatsBuilder.equivalentFocal(LAExif(focalLength: 150, cropFactor: 2), cameraCrop: nil), 300)
        // From what other photos of the same camera say.
        XCTAssertEqual(LAStatsBuilder.equivalentFocal(LAExif(focalLength: 50), cameraCrop: 1.6), 80)
        // Unknown without any of them.
        XCTAssertNil(LAStatsBuilder.equivalentFocal(LAExif(focalLength: 50), cameraCrop: nil))
        // A crop that makes no sense is ignored.
        XCTAssertNil(LAStatsBuilder.equivalentFocal(LAExif(focalLength: 50, cropFactor: 40), cameraCrop: nil))
    }

    func testCameraCropIsLearnedFromItsOtherPhotos() {
        // An APS-C camera that writes the 35 mm value on some photos and not on others.
        let records = [
            photo("Canon", "Canon EOS 90D", focal: 50, focal35: 80, time: t0),
            photo("Canon", "Canon EOS 90D", focal: 50, time: t0 + 100),
            photo("Canon", "Canon EOS 90D", focal: 100, time: t0 + 200),
        ]
        let stats = build(records)
        let all = stats.mode(.all)
        XCTAssertEqual(all.withFocal, 3)
        XCTAssertEqual(all.focalBuckets[LAFocalBucket.mm85.rawValue], 2, "80 mm twice")
        XCTAssertEqual(all.focalBuckets[LAFocalBucket.mm135.rawValue], 1, "160 mm")
    }

    func testCropFactorFromTheFocalPlaneResolution() {
        // A full-frame sensor 6000 px wide: 36 mm → 166.67 px/mm = 4233.4 px/inch.
        let properties: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Canon", kCGImagePropertyTIFFModel: "Canon EOS R6"],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifFocalLength: 50,
                kCGImagePropertyExifFocalPlaneXResolution: 4233.4,
                kCGImagePropertyExifFocalPlaneResolutionUnit: 2,
                kCGImagePropertyExifPixelXDimension: 6000,
                kCGImagePropertyExifPixelYDimension: 4000,
                kCGImagePropertyExifLensModel: "RF24-105mm F4 L IS USM",
                kCGImagePropertyExifISOSpeedRatings: [400],
                kCGImagePropertyExifDateTimeOriginal: "2025:06:01 17:42:10",
            ],
        ]
        let exif = LAExifReader.exif(from: properties)
        XCTAssertEqual(exif.cropFactor ?? 0, 1.0, accuracy: 0.02)
        XCTAssertEqual(exif.lens, "RF24-105mm F4 L IS USM")
        XCTAssertEqual(exif.iso, 400)
        XCTAssertEqual(exif.hour, 17)
        XCTAssertEqual(exif.make, "Canon")
        XCTAssertEqual(LAStatsBuilder.equivalentFocal(exif, cameraCrop: nil) ?? 0, 50, accuracy: 1)
    }

    // MARK: Counting modes

    func testBurstsCountedOnceAndFavoritesOnly() {
        var records: [LARecord] = []
        // A burst taken on the phone (PhotoKit burst id): 5 frames at 24 mm, one favorite.
        for frame in 0..<5 {
            records.append(photo("Apple", "iPhone 15 Pro", lens: "iPhone 15 Pro back triple camera 6.765mm f/1.78",
                                 focal: 6.765, focal35: 24, time: t0 + Double(frame) * 0.1, favorite: frame == 2, burst: "B1"))
        }
        // A camera burst (no burst id): 4 frames a tenth of a second apart at 300 mm.
        for frame in 0..<4 {
            records.append(photo("OM Digital Solutions", "OM-1", lens: "M.Zuiko 150-400mm", focal: 150, focal35: 300,
                                 time: t0 + 1000 + Double(frame) * 0.1, favorite: frame == 0))
        }
        // Two single photos with the same camera, far apart (not a burst), at 50 mm.
        records.append(photo("OM Digital Solutions", "OM-1", lens: "M.Zuiko 25mm F1.2", focal: 25, focal35: 50, time: t0 + 5000))
        records.append(photo("OM Digital Solutions", "OM-1", lens: "M.Zuiko 25mm F1.2", focal: 25, focal35: 50, time: t0 + 9000))
        let stats = build(records)

        XCTAssertEqual(stats.photos, 11)
        XCTAssertEqual(stats.bursts, 2)
        XCTAssertEqual(stats.inBursts, 9)

        let all = stats.mode(.all)
        XCTAssertEqual(all.photos, 11)
        XCTAssertEqual(all.focalBuckets[LAFocalBucket.mm24.rawValue], 5)
        XCTAssertEqual(all.focalBuckets[LAFocalBucket.mm300.rawValue], 4)
        XCTAssertEqual(all.focalBuckets[LAFocalBucket.mm50.rawValue], 2)
        XCTAssertEqual(all.topFocals.first?.mm, 24)

        let once = stats.mode(.burstsOnce)
        XCTAssertEqual(once.photos, 4, "each burst once, plus the two singles")
        XCTAssertEqual(once.focalBuckets[LAFocalBucket.mm24.rawValue], 1)
        XCTAssertEqual(once.focalBuckets[LAFocalBucket.mm300.rawValue], 1)
        XCTAssertEqual(once.focalBuckets[LAFocalBucket.mm50.rawValue], 2)
        XCTAssertEqual(once.topFocals.first?.mm, 50)

        let favorites = stats.mode(.favorites)
        XCTAssertEqual(favorites.photos, 2)
        XCTAssertEqual(favorites.focalBuckets[LAFocalBucket.mm24.rawValue], 1)
        XCTAssertEqual(favorites.focalBuckets[LAFocalBucket.mm300.rawValue], 1)
    }

    func testScreenshotsAndPhotosNotOnTheDeviceAreCountedApart() {
        let records = [
            photo(nil, nil, time: t0, screenshot: true),
            photo(nil, nil, time: t0 + 10, state: .notOnDevice),
            photo(nil, nil, time: t0 + 20, state: .noDetails),
            photo("Sony", "ILCE-7M4", lens: "FE 50mm F1.4 GM", focal: 50, focal35: 50, time: t0 + 30),
        ]
        let stats = build(records)
        XCTAssertEqual(stats.screenshots, 1)
        XCTAssertEqual(stats.photos, 3)
        XCTAssertEqual(stats.notOnDevice, 1)
        XCTAssertEqual(stats.noDetails, 1)
        XCTAssertEqual(stats.withDetails, 1)
        XCTAssertEqual(stats.mode(.all).photos, 1, "only photos with details count in the camera numbers")
        XCTAssertTrue(LAStatsWording.basis(stats).contains("1 is only in iCloud"))
    }

    // MARK: Cameras and lenses

    func testCameraRankingInAllThreeModes() {
        var records: [LARecord] = []
        // Camera A: one long burst of 10 frames (one favorite). Camera B: 4 separate photos (3 favorites).
        for frame in 0..<10 {
            records.append(photo("SONY", "ILCE-1", lens: "FE 600mm F4 GM OSS", focal: 600, time: t0 + Double(frame) * 0.05,
                                 favorite: frame == 0))
        }
        for index in 0..<4 {
            records.append(photo("FUJIFILM", "X-T5", lens: "XF16-55mmF2.8 R LM WR", focal: 23, focal35: 35,
                                 time: t0 + 10_000 + Double(index) * 600, favorite: index < 3))
        }
        let stats = build(records)
        XCTAssertEqual(stats.mode(.all).cameras.map(\.name), ["Sony ILCE-1", "Fujifilm X-T5"])
        XCTAssertEqual(stats.mode(.all).cameras.first?.count, 10)
        XCTAssertEqual(stats.mode(.all).cameras.first?.share ?? 0, 10.0 / 14, accuracy: 0.001)
        XCTAssertEqual(stats.mode(.burstsOnce).cameras.map(\.name), ["Fujifilm X-T5", "Sony ILCE-1"], "the burst counts once")
        XCTAssertEqual(stats.mode(.burstsOnce).cameras.map(\.count), [4, 1])
        XCTAssertEqual(stats.mode(.favorites).cameras.map(\.name), ["Fujifilm X-T5", "Sony ILCE-1"])
        XCTAssertEqual(stats.mode(.favorites).cameras.map(\.count), [3, 1])

        XCTAssertEqual(stats.mode(.all).lenses.first?.name, "FE 600mm F4 GM OSS")
        XCTAssertEqual(stats.mode(.burstsOnce).lenses.first?.name, "XF16-55mmF2.8 R LM WR")
        XCTAssertEqual(stats.mode(.favorites).lenses.first?.name, "XF16-55mmF2.8 R LM WR")

        XCTAssertEqual(LAStatsWording.camerasHeadline(stats.mode(.all), mode: .all), "You used the Sony ILCE-1 most: 71% of your photos.")
        XCTAssertEqual(LAStatsWording.camerasHeadline(stats.mode(.burstsOnce), mode: .burstsOnce),
                       "Counting each burst once, you used the Fujifilm X-T5 most: 80%.")
        XCTAssertEqual(LAStatsWording.camerasHeadline(stats.mode(.favorites), mode: .favorites),
                       "Most of your favorites come from the Fujifilm X-T5: 75%.")
        XCTAssertTrue(LAStatsWording.lensesHeadline(stats.mode(.all), mode: .all).hasPrefix("Your most used lens is the FE 600mm F4 GM OSS"))
    }

    func testCameraNamesAreGrouped() {
        XCTAssertEqual(LANames.camera(make: "NIKON CORPORATION", model: "NIKON Z 8")?.key, LANames.camera(make: "Nikon", model: "Z 8")?.key)
        XCTAssertEqual(LANames.camera(make: "NIKON CORPORATION", model: "NIKON Z 8")?.name, "Nikon Z 8")
        XCTAssertEqual(LANames.camera(make: "SONY", model: "ILCE-7M4")?.key, LANames.camera(make: "Sony", model: "ilce 7m4")?.key)
        XCTAssertEqual(LANames.camera(make: "Canon", model: "Canon EOS R5")?.name, "Canon EOS R5")
        XCTAssertEqual(LANames.camera(make: "Canon", model: "Canon EOS R5")?.key, LANames.camera(make: "Canon", model: "EOS  R5 ")?.key)
        XCTAssertEqual(LANames.camera(make: "OM Digital Solutions", model: "OM-1")?.name, "OM System OM-1")
        XCTAssertEqual(LANames.camera(make: "OLYMPUS CORPORATION", model: "E-M1MarkII")?.name, "Olympus E-M1MarkII")
        XCTAssertEqual(LANames.camera(make: "Apple", model: "iPhone 15 Pro")?.name, "iPhone 15 Pro")
        XCTAssertNotEqual(LANames.camera(make: "Sony", model: "ILCE-7M4")?.key, LANames.camera(make: "Sony", model: "ILCE-7M3")?.key)
        XCTAssertNil(LANames.camera(make: nil, model: nil))
    }

    func testLensNamesAreGroupedAndTheMostCommonSpellingShows() {
        let a = LANames.lensKey("FE 100-400mm F4.5-5.6 GM OSS", make: "SONY")
        let b = LANames.lensKey("Sony FE 100\u{2013}400 mm F4.5\u{2013}5.6 GM OSS", make: "SONY")
        let c = LANames.lensKey("fe 100-400MM f4.5-5.6 gm oss", make: nil)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a, c)
        XCTAssertNotEqual(a, LANames.lensKey("FE 70-200mm F2.8 GM OSS II", make: "SONY"))

        var records: [LARecord] = []
        for index in 0..<3 {
            records.append(photo("SONY", "ILCE-7M4", lens: "FE 100-400mm F4.5-5.6 GM OSS", focal: 400, time: t0 + Double(index) * 100))
        }
        records.append(photo("Sony", "ILCE-7M4", lens: "Sony FE 100-400mm F4.5-5.6 GM OSS", focal: 400, time: t0 + 1000))
        records.append(photo("Sony", "ILCE-7M4", lens: nil, focal: 50, time: t0 + 2000))
        let lenses = build(records).mode(.all).lenses
        XCTAssertEqual(lenses.count, 2)
        XCTAssertEqual(lenses[0].name, "FE 100-400mm F4.5-5.6 GM OSS")
        XCTAssertEqual(lenses[0].count, 4)
        XCTAssertEqual(lenses[1].name, LAStatsBuilder.unknownLens, "shown, not hidden")
        XCTAssertTrue(lenses[1].isUnknown)
        XCTAssertEqual(lenses[1].count, 1)
    }

    func testUnknownLensStaysVisibleEvenBelowTheTop() {
        var records: [LARecord] = []
        for index in 0..<12 {
            for frame in 0..<(12 - index) {
                records.append(photo("Sony", "ILCE-7M4", lens: "Lens \(index)mm", focal: 50,
                                     time: t0 + Double(index * 1000 + frame * 50)))
            }
        }
        records.append(photo("Sony", "ILCE-7M4", lens: nil, focal: 50, time: t0 + 99_000))
        let lenses = build(records).mode(.all).lenses
        XCTAssertEqual(lenses.count, LAStatsBuilder.rankLimit + 1)
        XCTAssertEqual(lenses.last?.name, LAStatsBuilder.unknownLens)
    }

    func testEachBuiltInPhoneLensIsALens() {
        let backLenses = [2.22, 6.765, 9.0]
        XCTAssertEqual(LANames.phoneLens("iPhone 15 Pro back triple camera 2.22mm f/2.2", backLenses: backLenses), .ultraWide)
        XCTAssertEqual(LANames.phoneLens("iPhone 15 Pro back triple camera 6.765mm f/1.78", backLenses: backLenses), .main)
        XCTAssertEqual(LANames.phoneLens("iPhone 15 Pro back triple camera 9mm f/2.8", backLenses: backLenses), .telephoto)
        XCTAssertEqual(LANames.phoneLens("iPhone 15 Pro front camera 2.69mm f/1.9", backLenses: backLenses), .front)
        // Two back lenses: ultra wide + main, or main + telephoto.
        XCTAssertEqual(LANames.phoneLens("iPhone 13 back dual wide camera 1.54mm f/2.4", backLenses: [1.54, 5.1]), .ultraWide)
        XCTAssertEqual(LANames.phoneLens("iPhone 13 back dual wide camera 5.1mm f/1.6", backLenses: [1.54, 5.1]), .main)
        XCTAssertEqual(LANames.phoneLens("iPhone X back dual camera 6mm f/2.4", backLenses: [4, 6]), .telephoto)
        XCTAssertEqual(LANames.phoneLens("iPhone SE back camera 3.99mm f/1.8", backLenses: [3.99]), .main)

        let records = [
            photo("Apple", "iPhone 15 Pro", lens: "iPhone 15 Pro back triple camera 2.22mm f/2.2", focal: 2.22, focal35: 13, time: t0),
            photo("Apple", "iPhone 15 Pro", lens: "iPhone 15 Pro back triple camera 6.765mm f/1.78", focal: 6.765, focal35: 24, time: t0 + 100),
            photo("Apple", "iPhone 15 Pro", lens: "iPhone 15 Pro back triple camera 6.765mm f/1.78", focal: 6.765, focal35: 48, time: t0 + 200),
            photo("Apple", "iPhone 15 Pro", lens: "iPhone 15 Pro back triple camera 9mm f/2.8", focal: 9, focal35: 120, time: t0 + 300),
        ]
        let lenses = build(records).mode(.all).lenses
        XCTAssertEqual(lenses.first?.name, "iPhone 15 Pro \u{00B7} Main")
        XCTAssertEqual(lenses.first?.count, 2, "2x on the main camera is still the main lens")
        XCTAssertEqual(Set(lenses.map(\.name)), ["iPhone 15 Pro \u{00B7} Main", "iPhone 15 Pro \u{00B7} Ultra Wide", "iPhone 15 Pro \u{00B7} Telephoto"])
    }

    // MARK: Sentences

    func testFocalSentences() {
        var all = LAModeStats()
        all.topFocals = [(24, 10), (50, 6), (300, 3)]
        XCTAssertEqual(LAStatsWording.focalHeadline(all, mode: .all), "Your most used focal length is 24 mm, then 50 mm and 300 mm.")
        XCTAssertEqual(LAStatsWording.focalHeadline(LAModeStats(), mode: .all), "No focal lengths to show yet.")

        var library = LAModeStats()
        library.focalBuckets[LAFocalBucket.mm24.rawValue] = 60
        library.focalBuckets[LAFocalBucket.mm300.rawValue] = 40
        library.withFocal = 100
        var favorites = LAModeStats()
        favorites.focalBuckets[LAFocalBucket.mm24.rawValue] = 4
        favorites.focalBuckets[LAFocalBucket.mm300.rawValue] = 6
        favorites.withFocal = 10
        XCTAssertEqual(LAStatsWording.favoritesCompared(all: library, favorites: favorites),
                       "Your favorites lean longer than your library: half are 300 mm or more.")
        XCTAssertEqual(LAStatsWording.favoritesCompared(all: favorites, favorites: library),
                       "Your favorites lean wider than your library: half are 24 mm or less.")
    }

    func testOtherSentences() {
        XCTAssertEqual(LAStatsWording.hoursHeadline(Array(repeating: 0, count: 16) + [5, 9] + Array(repeating: 0, count: 6)),
                       "You take the most photos between 4 pm and 6 pm.")
        XCTAssertEqual(LAStatsWording.yearsHeadline([LAYearLine(year: 2024, photos: 12340, favorites: 1),
                                                     LAYearLine(year: 2025, photos: 900, favorites: 0)]),
                       "You took the most photos in 2024: 12,340.")
        var stats = LAStats()
        stats.photos = 100
        stats.inBursts = 18
        stats.bursts = 4
        XCTAssertEqual(LAStatsWording.burstsHeadline(stats), "18% of your photos are in bursts (4 bursts).")
        XCTAssertEqual(LAStatsWording.percent(0.004), "under 1%")
        XCTAssertEqual(LAStatsBuilder.nearestStop(5.0), 5.6)
        XCTAssertEqual(LAStatsBuilder.nearestStop(6.3), 5.6)
        XCTAssertEqual(LAStatsBuilder.stopText(2.8), "2.8")
        XCTAssertEqual(LAStatsBuilder.stopText(8), "8")
    }
}

// MARK: - Suggestions

final class LibraryAnalysisSuggestionTests: XCTestCase {
    private func candidate(_ id: String, score: Double, time: Double, burst: String? = nil, favorite: Bool = false,
                           utility: Bool = false, screenshot: Bool = false) -> LARecord {
        var stub = LAAssetStub(id: id, modified: 1, created: time, favorite: favorite, burstID: burst, pixelWidth: 6000, pixelHeight: 4000)
        if screenshot { stub.subtypes = [.screenshot] }
        var record = LARecord(stub: stub)
        record.pixels.aesthetics = score
        record.pixels.isUtility = utility
        return record
    }

    private func time(_ year: Int, _ day: Int, _ seconds: Double = 0) -> Double {
        LATestCalendar.utc.date(from: DateComponents(year: year, month: 5, day: day))!.timeIntervalSince1970 + seconds
    }

    func testOnePerBurstAndMomentAndLeavesOutWhatShouldNotBeSuggested() {
        let candidates = [
            candidate("burst-a", score: 0.95, time: time(2025, 1), burst: "B"),
            candidate("burst-b", score: 0.94, time: time(2025, 1, 500), burst: "B"),
            candidate("moment", score: 0.93, time: time(2025, 2, 30)),
            candidate("moment-twin", score: 0.92, time: time(2025, 2, 60)),
            candidate("fav", score: 0.99, time: time(2025, 3), favorite: true),
            candidate("receipt", score: 0.98, time: time(2025, 4), utility: true),
            candidate("shot", score: 0.97, time: time(2025, 5), screenshot: true),
            candidate("dull", score: 0.2, time: time(2025, 6)),
            candidate("gone", score: 0.9, time: time(2025, 7)),
        ]
        let picked = LASuggestions.favorites(candidates, dismissed: ["gone"], calendar: LATestCalendar.utc).map(\.id)
        XCTAssertEqual(picked, ["burst-a", "moment"])
    }

    func testAtMostTwoADayAndSpreadAcrossYears() {
        var candidates: [LARecord] = []
        // One great trip in 2025: 20 photos on one day, hours apart.
        for index in 0..<20 {
            candidates.append(candidate("trip-\(index)", score: 0.99 - Double(index) * 0.001, time: time(2025, 10, Double(index) * 3600)))
        }
        // Good photos on other days in earlier years.
        for year in [2021, 2022, 2023] {
            for day in 1...6 {
                candidates.append(candidate("y\(year)-\(day)", score: 0.7 + Double(day) * 0.01, time: time(year, day * 3)))
            }
        }
        let picked = LASuggestions.favorites(candidates, limit: 12, calendar: LATestCalendar.utc)
        XCTAssertEqual(picked.filter { $0.id.hasPrefix("trip") }.count, 2, "one day gives at most two")
        XCTAssertEqual(Set(picked.map(\.year)), [2021, 2022, 2023, 2025])
        XCTAssertEqual(picked.count, 12)
        XCTAssertEqual(picked.first?.year, 2025, "newest year first")
        let counts = Dictionary(grouping: picked, by: \.year).mapValues(\.count)
        XCTAssertGreaterThanOrEqual(counts[2021] ?? 0, 3)
    }

    func testSlidesNeedAScore() {
        var a = candidate("a", score: 0.8, time: time(2025, 1))
        a.slideScore = 0.7
        a.pixels.slide = LASlideMeasure(side: .left, calmFraction: 0.5, tone: .light, subjectStrength: 0.8)
        let b = candidate("b", score: 0.9, time: time(2025, 2))
        XCTAssertEqual(LASuggestions.slides([a, b], calendar: LATestCalendar.utc).map(\.id), ["a"])
    }
}

// MARK: - Negative space

final class NegativeSpaceTests: XCTestCase {
    /// A smooth sky (brighter at the top) with an optional textured subject.
    private func image(width: Int = 192, height: Int = 108, subjectX: Double?, subjectY: Double = 0.55, radius: Double = 0.2,
                       sky: Float = 0.6) -> NegativeSpace.Luma {
        var pixels = [Float](repeating: 0, count: width * height)
        var seed: UInt32 = 7
        for y in 0..<height {
            for x in 0..<width {
                var v = sky + 0.15 * Float(height - y) / Float(height)
                if let subjectX {
                    let dx = (Double(x) / Double(width) - subjectX) * Double(width) / Double(height)
                    let dy = Double(y) / Double(height) - subjectY
                    if dx * dx + dy * dy < radius * radius {
                        seed = seed &* 1_103_515_245 &+ 12_345
                        v = 0.1 + Float(seed % 1000) / 1000 * 0.5
                    }
                }
                pixels[y * width + x] = v
            }
        }
        return NegativeSpace.Luma(width: width, height: height, pixels: pixels)
    }

    func testPlainSkyWithASubjectOnOneSidePasses() throws {
        let measure = try XCTUnwrap(NegativeSpace.measure(image(subjectX: 0.8)))
        XCTAssertEqual(measure.side, .left)
        XCTAssertGreaterThanOrEqual(measure.calmFraction, 0.4)
        XCTAssertEqual(measure.tone, .dark, "a bright sky takes dark text")
        let mirrored = try XCTUnwrap(NegativeSpace.measure(image(subjectX: 0.2)))
        XCTAssertEqual(mirrored.side, .right)
        let darkSky = try XCTUnwrap(NegativeSpace.measure(image(subjectX: 0.8, sky: 0.15)))
        XCTAssertEqual(darkSky.tone, .light)
    }

    func testSubjectAtTheBottomLeavesTheTopForText() throws {
        let measure = try XCTUnwrap(NegativeSpace.measure(image(subjectX: 0.5, subjectY: 0.85, radius: 0.13)))
        XCTAssertEqual(measure.side, .top)
    }

    func testBusyTextureFails() {
        var seed: UInt32 = 3
        let pixels = (0..<(192 * 108)).map { _ -> Float in
            seed = seed &* 1_103_515_245 &+ 12_345
            return Float(seed % 1000) / 1000
        }
        XCTAssertNil(NegativeSpace.measure(NegativeSpace.Luma(width: 192, height: 108, pixels: pixels)))
    }

    func testCentredSubjectFails() {
        XCTAssertNil(NegativeSpace.measure(image(subjectX: 0.5, subjectY: 0.5, radius: 0.22)))
    }

    func testPlainImageWithNothingToLookAtFails() {
        XCTAssertNil(NegativeSpace.measure(image(subjectX: nil)))
    }

    func testSalientBoxCoversTheCalmSideFails() {
        // Vision says the salient object fills the left: that side is not calm.
        let box = NegativeSpace.Box(x: 0, y: 0, width: 0.6, height: 1)
        let measure = NegativeSpace.measure(image(subjectX: 0.8), salient: [box])
        XCTAssertNotEqual(measure?.side, .left)
    }

    func testSlideScoreNeedsLandscapeResolutionAndNoUtility() {
        let measure = LASlideMeasure(side: .left, calmFraction: 0.5, tone: .dark, subjectStrength: 0.8)
        XCTAssertNotNil(NegativeSpace.slideScore(measure: measure, aesthetics: 0.7, width: 6000, height: 4000, isUtility: false))
        XCTAssertNil(NegativeSpace.slideScore(measure: measure, aesthetics: 0.7, width: 4000, height: 6000, isUtility: false), "portrait")
        XCTAssertNil(NegativeSpace.slideScore(measure: measure, aesthetics: 0.7, width: 1200, height: 800, isUtility: false), "too small")
        XCTAssertNil(NegativeSpace.slideScore(measure: measure, aesthetics: 0.7, width: 6000, height: 4000, isUtility: true))
        XCTAssertNil(NegativeSpace.slideScore(measure: measure, aesthetics: 0.2, width: 6000, height: 4000, isUtility: false), "dull")
        XCTAssertNil(NegativeSpace.slideScore(measure: nil, aesthetics: 0.9, width: 6000, height: 4000, isUtility: false))
        let better = NegativeSpace.slideScore(measure: measure, aesthetics: 0.9, width: 6000, height: 4000, isUtility: false) ?? 0
        let worse = NegativeSpace.slideScore(measure: measure, aesthetics: 0.5, width: 6000, height: 4000, isUtility: false) ?? 0
        XCTAssertGreaterThan(better, worse)
    }

    func testScoresAreScaledToOneRange() {
        XCTAssertEqual(LAPixelAnalyzer.visionScore(-1), 0)
        XCTAssertEqual(LAPixelAnalyzer.visionScore(1), 1)
        XCTAssertEqual(LAPixelAnalyzer.visionScore(0), 0.5)
        XCTAssertEqual(LAPixelAnalyzer.nimaScore(1), 0)
        XCTAssertEqual(LAPixelAnalyzer.nimaScore(10), 1)
        XCTAssertEqual(LAPixelAnalyzer.nimaScore(5.5), 0.5)
    }
}

// MARK: - Background task and notification

final class LAFakeScheduler: LATaskScheduling, @unchecked Sendable {
    var submissions: [(identifier: String, requiresPower: Bool, earliest: Date?)] = []
    var cancels = 0
    func submit(identifier: String, requiresPower: Bool, earliestBegin: Date?) throws {
        submissions.append((identifier, requiresPower, earliestBegin))
    }
    func cancel(identifier: String) { cancels += 1 }
}

final class LAFakeTask: NightTaskHandle, @unchecked Sendable {
    var expirationHandler: (() -> Void)?
    private let lock = NSLock()
    private(set) var completions: [Bool] = []
    func setTaskCompleted(success: Bool) {
        lock.lock()
        completions.append(success)
        lock.unlock()
    }
    var count: Int { lock.lock(); defer { lock.unlock() }; return completions.count }
}

final class LibraryAnalysisBackgroundTests: LibraryAnalysisTestCase {
    func testExpirationStopsSavesAndCompletesOnce() async {
        let runStore = self.runStore
        runStore.update { $0.phase = .running }
        let scheduler = LAFakeScheduler()
        let expired = LAStopFlag()
        let controller = LABackgroundController(identifier: "example.app.library-analysis", scheduler: scheduler, runStore: runStore,
                                                work: {
                                                    while !expired.isExpired { try? await Task.sleep(nanoseconds: 2_000_000) }
                                                    return .paused(.expired)
                                                },
                                                expire: { expired.expire() },
                                                isEnabled: { true }, requiresPower: { false }, access: { .full })
        let task = LAFakeTask()
        let job = controller.handle(task)
        XCTAssertNotNil(task.expirationHandler, "set before the work starts")
        task.expirationHandler?()
        XCTAssertTrue(expired.isExpired)
        XCTAssertEqual(task.completions, [false], "completed at once")
        let state = runStore.load()
        XCTAssertEqual(state.phase, .paused)
        XCTAssertEqual(state.pauseReason, .expired)
        await job.value
        XCTAssertEqual(task.completions, [false], "exactly once")
        XCTAssertFalse(scheduler.submissions.isEmpty, "asks for the next run")
        XCTAssertEqual(scheduler.submissions.last?.requiresPower, false)
        withExtendedLifetime(controller) {}
    }

    func testFinishedWorkCompletesWithSuccess() async {
        let scheduler = LAFakeScheduler()
        let runStore = self.runStore
        let controller = LABackgroundController(identifier: "x", scheduler: scheduler, runStore: runStore,
                                                work: {
                                                    runStore.update { $0.phase = .finished; $0.finishedAt = Date() }
                                                    return .finished
                                                },
                                                expire: {}, isEnabled: { true }, requiresPower: { true }, access: { .full })
        let task = LAFakeTask()
        await controller.handle(task).value
        XCTAssertEqual(task.completions, [true])
        XCTAssertEqual(scheduler.submissions.last?.requiresPower, true)
        XCTAssertNotNil(scheduler.submissions.last?.earliest, "a finished analysis looks again in a week")
        withExtendedLifetime(controller) {}
    }

    func testWhenTheNextRunIsAskedFor() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var state = LARunState()
        XCTAssertEqual(LABackgroundPlan.next(state: state, enabled: true, access: .full, now: now), .none, "never started")
        state.phase = .running
        XCTAssertEqual(LABackgroundPlan.next(state: state, enabled: true, access: .full, now: now), .submit(earliestBegin: nil))
        XCTAssertEqual(LABackgroundPlan.next(state: state, enabled: false, access: .full, now: now), .none, "switched off")
        XCTAssertEqual(LABackgroundPlan.next(state: state, enabled: true, access: .none, now: now), .none, "no access")
        state.phase = .paused
        state.pauseReason = .user
        XCTAssertEqual(LABackgroundPlan.next(state: state, enabled: true, access: .full, now: now), .none, "the person's Pause holds")
        state.pauseReason = .hot
        XCTAssertEqual(LABackgroundPlan.next(state: state, enabled: true, access: .full, now: now), .submit(earliestBegin: nil))
        state.phase = .finished
        state.finishedAt = now
        XCTAssertEqual(LABackgroundPlan.next(state: state, enabled: true, access: .limited, now: now),
                       .submit(earliestBegin: now.addingTimeInterval(LABackgroundPlan.refreshInterval)))
    }

    func testOneNotificationPerRunAndOnlyWithPermission() {
        var state = LARunState()
        state.phase = .finished
        state.analysedThisRun = 1200
        guard case .post(let title, let body) = LibraryAnalysisReminder.action(state: state, permission: .allowed) else {
            return XCTFail("expected a notification")
        }
        XCTAssertEqual(title, "Library Analysis is ready")
        XCTAssertTrue(body.hasPrefix("Analyzed 1,200 photos."))
        XCTAssertEqual(LibraryAnalysisReminder.action(state: state, permission: .notDetermined), .none, "never asks")
        XCTAssertEqual(LibraryAnalysisReminder.action(state: state, permission: .denied), .none)
        state.notifiedRunID = state.runID
        XCTAssertEqual(LibraryAnalysisReminder.action(state: state, permission: .allowed), .none, "already told")
        state.notifiedRunID = nil
        state.analysedThisRun = 0
        XCTAssertEqual(LibraryAnalysisReminder.action(state: state, permission: .allowed), .none, "nothing new")
        state.analysedThisRun = 3
        state.phase = .paused
        XCTAssertEqual(LibraryAnalysisReminder.action(state: state, permission: .allowed), .none, "not finished")
    }

    func testInfoPlistPermitsTheBackgroundTask() throws {
        let plistURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let identifiers = try XCTUnwrap(plist["BGTaskSchedulerPermittedIdentifiers"] as? [String])
        XCTAssertTrue(identifiers.contains("$(PRODUCT_BUNDLE_IDENTIFIER)" + LABackgroundController.identifierSuffix))
        XCTAssertTrue((plist["UIBackgroundModes"] as? [String] ?? []).contains("processing"))
    }

    func testRunnerRunsOneAtATimeAndPausesOnRequest() async {
        let library = LAFakeLibrary(laStubs(years: [2025], perYear: 40))
        let analyzer = LAFakeAnalyzer()
        let directory = self.directory!
        let runner = LibraryAnalysisRunner(store: LibraryAnalysisStore(directory: directory),
                                           runStore: LibraryAnalysisRunStore(directory: directory)) { store, runStore in
            let engine = LibraryAnalysisEngine(library: library, analyzer: analyzer, store: store, runStore: runStore,
                                               conditions: LAFakeConditions(), clock: LAFakeClock())
            engine.chunkSize = 5
            // The fake clock turns the 45 s per-photo budget into 45 ms of real time: on a loaded Mac the budget
            // could run out before the fake analysis even started, so a photo was skipped as "took too long"
            // without being analysed (39 calls, not 40). This test is about pausing and resuming, not the budget.
            engine.assetBudget = 600_000
            return engine
        }
        runner.log = { _ in }
        analyzer.beforeAnalyse = { id in if id == "p2025-30" { runner.pauseByUser() } }
        let first = runner.start()
        let second = runner.start()
        let outcome = await first.value
        let same = await second.value
        XCTAssertEqual(outcome, .paused(.user))
        XCTAssertEqual(same, outcome, "the second start joined the first run")
        XCTAssertFalse(runner.isRunning)
        XCTAssertLessThan(analyzer.calls.count, 40)
        let resumed = await runner.start().value
        XCTAssertEqual(resumed, .finished)
        XCTAssertEqual(analyzer.calls.count, 40)
    }

    func testTodayCardShowsOnlyWhileRunningOrWithNewResults() {
        var state = LARunState()
        XCTAssertNil(TodayLibraryAnalysis.card(state: state, analysed: 0))
        state.phase = .running
        state.total = 11070
        let card = TodayLibraryAnalysis.card(state: state, analysed: 4212)
        XCTAssertEqual(card?.detail, "4,212 of 11,070 photos analyzed")
        XCTAssertEqual(card?.title, "Library Analysis")
        state.phase = .paused
        state.pauseReason = .user
        XCTAssertNil(TodayLibraryAnalysis.card(state: state, analysed: 4212), "paused by the person and nothing new")
        state.phase = .finished
        XCTAssertNil(TodayLibraryAnalysis.card(state: state, analysed: 11070))
        state.hasUnseenResults = true
        XCTAssertEqual(TodayLibraryAnalysis.card(state: state, analysed: 11070)?.title, "Library Analysis is ready")
    }
}
