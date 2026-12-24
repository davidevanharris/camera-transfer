import XCTest
@testable import CameraTransfer

/// Fix Times and Add Locations: synthetic instants and open-ocean coordinates only.
final class TravelTimesTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_700_000_000)
    private let h: TimeInterval = 3600
    // Open ocean, South Pacific.
    private let lat = -40.0, lon = -120.0

    private func phone(_ id: String, _ hours: Double, offset: Int?, lat: Double? = nil, lon: Double? = nil,
                       source: TravelZoneSource = .exifOffset) -> PhoneSample {
        PhoneSample(id: id, instant: base.addingTimeInterval(hours * h), latitude: lat ?? self.lat, longitude: lon ?? self.lon,
                    offsetSeconds: offset, source: offset == nil ? nil : source)
    }

    private func clock(_ key: String, offset: Int, confirmed: Bool = true) -> CameraHomeClock {
        CameraHomeClock(cameraKey: key, zoneIdentifier: "UTC", fixedOffsetSeconds: offset, confirmed: confirmed)
    }

    // MARK: Zones

    func testCrossingZonesMidDay() {
        let timeline = TravelTimeline(samples: [
            phone("a", 8, offset: 3600), phone("b", 12, offset: 3600),
            phone("c", 13, offset: 7200), phone("d", 17, offset: 7200)
        ])
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(10 * h)), .known(offsetSeconds: 3600, approximate: false))
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(12 * h + 600)), .known(offsetSeconds: 3600, approximate: false))
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(13 * h - 600)), .known(offsetSeconds: 7200, approximate: false))
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(12.5 * h)), .undecided(.zonesDisagree))
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(15 * h)), .known(offsetSeconds: 7200, approximate: false))
    }

    func testFlightGapUsesZoneOnlyWhenBothSidesAgree() {
        let disagree = TravelTimeline(samples: [phone("a", 0, offset: 0), phone("b", 14, offset: 9 * 3600)])
        XCTAssertEqual(disagree.zone(at: base.addingTimeInterval(7 * h)), .undecided(.zonesDisagree))
        let agree = TravelTimeline(samples: [phone("a", 0, offset: 0), phone("b", 14, offset: 0)])
        XCTAssertEqual(agree.zone(at: base.addingTimeInterval(7 * h)), .known(offsetSeconds: 0, approximate: false))
    }

    func testFlightPhotoIsStillMovedButListedAsCouldNotDecide() {
        let timeline = TravelTimeline(samples: [phone("a", 0, offset: 0), phone("b", 14, offset: 9 * 3600)])
        let reading = base.addingTimeInterval(7 * h)  // clock on UTC
        let item = TravelItem(id: "x", cameraKey: "sony", cameraClock: reading, currentDate: reading.addingTimeInterval(-9 * h),
                              hasLocation: true)
        let plan = TravelFixPlanner.plan(items: [item], timeline: timeline, clocks: ["sony": clock("sony", offset: 0)],
                                         options: TravelOptions())
        XCTAssertEqual(plan.timeMoves, 1)
        XCTAssertEqual(plan.undecided.first?.reason, .zonesDisagree)
        XCTAssertEqual(plan.undecided.first?.stillChanged, true)
        XCTAssertNil(plan.changes.first?.localOffsetSeconds)
    }

    func testBeforeFirstAndAfterLastPhonePhoto() {
        let timeline = TravelTimeline(samples: [phone("a", 10, offset: 3600), phone("b", 12, offset: 3600)])
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(5 * h)), .known(offsetSeconds: 3600, approximate: false))
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(3 * h)), .undecided(.outsidePhonePhotos))
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(17 * h)), .known(offsetSeconds: 3600, approximate: false))
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(19 * h)), .undecided(.outsidePhonePhotos))
        XCTAssertEqual(TravelTimeline(samples: []).zone(at: base), .undecided(.noPhonePhotos))
    }

    func testDaylightSavingChangeAtDestination() {
        let timeline = TravelTimeline(samples: [
            phone("a", 0, offset: 3600), phone("b", 20, offset: 3600), phone("c", 30, offset: 7200), phone("d", 40, offset: 7200)
        ])
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(10 * h)).offsetSeconds, 3600)
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(35 * h)).offsetSeconds, 7200)
        XCTAssertNil(timeline.zone(at: base.addingTimeInterval(25 * h)).offsetSeconds)
    }

    func testEstimatedZoneIsApproximateAndNeverDecidesAMoveAlone() {
        let timeline = TravelTimeline(samples: [phone("a", 0, offset: -8 * 3600, source: .estimated)])
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(h)), .known(offsetSeconds: -8 * 3600, approximate: true))
        let reading = base.addingTimeInterval(h)
        let item = TravelItem(id: "x", cameraKey: "sony", cameraClock: reading, currentDate: reading.addingTimeInterval(3 * h),
                              hasLocation: true)
        let plan = TravelFixPlanner.plan(items: [item], timeline: timeline, clocks: ["sony": clock("sony", offset: 0)],
                                         options: TravelOptions())
        XCTAssertEqual(plan.undecided.first?.reason, .onlyEstimated)
        XCTAssertEqual(plan.changes.first?.localOffsetApproximate, true)
    }

    func testDateLine() {
        let timeline = TravelTimeline(samples: [
            phone("w", 0, offset: 13 * 3600, lat: -20, lon: 179.99),
            phone("e", 1, offset: 13 * 3600, lat: -20, lon: -179.99)
        ])
        let location = timeline.location(at: base.addingTimeInterval(0.5 * h))
        XCTAssertEqual(location?.method, .interpolated)
        XCTAssertEqual(abs(location?.longitude ?? 0), 180, accuracy: 0.001)
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(0.5 * h)).offsetSeconds, 13 * 3600)
    }

    func testHalfHourZones() {
        XCTAssertEqual(TravelZoneSampling.parseOffset("+05:30"), 19_800)
        XCTAssertEqual(TravelZoneSampling.parseOffset("-03:30"), -12_600)
        XCTAssertEqual(TravelZoneSampling.parseOffset("+12:45"), 45_900)
        XCTAssertEqual(TravelZoneSampling.parseOffset("Z"), 0)
        XCTAssertNil(TravelZoneSampling.parseOffset("05:30"))
        XCTAssertEqual(CameraHomeClock.utcLabel(19_800), "UTC+5:30")
        XCTAssertEqual(CameraHomeClock.utcLabel(-3 * 3600), "UTC\u{2212}3")
        // Derived from DateTimeOriginal: the instant plus 5:30, a few seconds off.
        let instant = base
        let local = base.addingTimeInterval(19_800 + 3)
        let derived = TravelZoneSampling.offset(offsetText: nil, dateTimeOriginal: local, instant: instant)
        XCTAssertEqual(derived?.offset, 19_800)
        XCTAssertEqual(derived?.source, .derived)
        XCTAssertNil(TravelZoneSampling.offset(offsetText: nil, dateTimeOriginal: base.addingTimeInterval(20 * h), instant: instant))
    }

    // MARK: Camera clocks

    func testFixedAndDaylightSavingHomeClocks() throws {
        let fixed = clock("sony", offset: 3600)
        let reading = base
        XCTAssertEqual(fixed.instant(fromCameraClock: reading), base.addingTimeInterval(-3600))
        XCTAssertEqual(fixed.cameraClock(at: fixed.instant(fromCameraClock: reading)), reading)

        // A zone with daylight saving (southern summer around January, winter around July).
        let zone = try XCTUnwrap(TimeZone(identifier: "Pacific/Chatham"))
        var dst = CameraHomeClock(cameraKey: "om5", zoneIdentifier: zone.identifier, followsDaylightSaving: true,
                                  fixedOffsetSeconds: zone.secondsFromGMT(for: base), confirmed: true)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let january = utc.date(from: DateComponents(year: 2030, month: 1, day: 15, hour: 12))!
        let july = utc.date(from: DateComponents(year: 2030, month: 7, day: 15, hour: 12))!
        let summerInstant = dst.instant(fromCameraClock: january)
        let winterInstant = dst.instant(fromCameraClock: july)
        XCTAssertEqual(january.timeIntervalSince(summerInstant), TimeInterval(zone.secondsFromGMT(for: summerInstant)))
        XCTAssertEqual(july.timeIntervalSince(winterInstant), TimeInterval(zone.secondsFromGMT(for: winterInstant)))
        XCTAssertNotEqual(zone.secondsFromGMT(for: summerInstant), zone.secondsFromGMT(for: winterInstant))
        // Not following daylight saving: the same offset all year.
        dst.followsDaylightSaving = false
        XCTAssertEqual(january.timeIntervalSince(dst.instant(fromCameraClock: january)),
                       july.timeIntervalSince(dst.instant(fromCameraClock: july)))
    }

    func testDriftIsTakenOff() {
        var fast = clock("sony", offset: 0)
        fast.driftSeconds = 90
        XCTAssertEqual(fast.instant(fromCameraClock: base), base.addingTimeInterval(-90))
    }

    func testTwoCamerasWithDifferentHomeZones() {
        let timeline = TravelTimeline(samples: [phone("a", -2, offset: 3 * 3600), phone("b", 4, offset: 3 * 3600)])
        let instant = base
        let sony = TravelItem(id: "s", cameraKey: "sony", cameraClock: instant, currentDate: instant.addingTimeInterval(-3 * h),
                              hasLocation: true)
        let ricoh = TravelItem(id: "r", cameraKey: "ricoh", cameraClock: instant.addingTimeInterval(9 * h),
                               currentDate: instant.addingTimeInterval(6 * h), hasLocation: true)
        let plan = TravelFixPlanner.plan(items: [sony, ricoh], timeline: timeline,
                                         clocks: ["sony": clock("sony", offset: 0), "ricoh": clock("ricoh", offset: 9 * 3600)],
                                         options: TravelOptions())
        let byID = Dictionary(uniqueKeysWithValues: plan.changes.map { ($0.id, $0) })
        XCTAssertEqual(byID["s"]?.newDate, instant)
        XCTAssertEqual(byID["r"]?.newDate, instant)
        XCTAssertEqual(byID["s"]?.localOffsetSeconds, 3 * 3600)
        XCTAssertEqual(byID["r"]?.localClock, instant.addingTimeInterval(3 * h))
    }

    func testUnconfirmedCameraIsNeverChanged() {
        let timeline = TravelTimeline(samples: [phone("a", 0, offset: 0)])
        let item = TravelItem(id: "x", cameraKey: "sony", cameraClock: base, currentDate: base.addingTimeInterval(5 * h), hasLocation: false)
        let plan = TravelFixPlanner.plan(items: [item], timeline: timeline, clocks: ["sony": clock("sony", offset: 0, confirmed: false)],
                                         options: TravelOptions())
        XCTAssertTrue(plan.changes.isEmpty)
        XCTAssertEqual(plan.unconfirmedCameras, ["sony"])
        XCTAssertEqual(plan.undecided.first?.reason, .cameraNotConfirmed)
    }

    func testSuggesterFindsOffsetAndDrift() {
        let gaps: [TimeInterval] = [0, 1_100, 2_900, 4_100, 7_700, 9_300, 13_000, 14_100, 18_500, 21_000, 26_000, 27_700]
        let phoneInstants = gaps.map { base.addingTimeInterval($0) }
        // Camera clock on UTC+2, 40 s fast, frames taken 20 s after phone photos.
        let readings = (0..<8).map { phoneInstants[$0].addingTimeInterval(7_200 + 40 + 20) }
        let suggestion = CameraClockSuggester.suggest(cameraClocks: readings, phoneInstants: phoneInstants)
        XCTAssertEqual(suggestion?.offsetSeconds, 7_200)
        XCTAssertEqual(suggestion?.driftSeconds, 60)
        XCTAssertNil(CameraClockSuggester.suggest(cameraClocks: Array(readings.prefix(2)), phoneInstants: phoneInstants))
        let fixedZone = CameraClockSuggester.zone(forOffset: 19_800, device: TimeZone(secondsFromGMT: 0)!, at: base)
        XCTAssertEqual(fixedZone.secondsFromGMT(for: base), 19_800)
    }

    // MARK: Locations

    func testLocationRules() {
        let timeline = TravelTimeline(samples: [
            phone("a", 0, offset: 0, lat: -40.0, lon: -120.0),
            phone("b", 1, offset: 0, lat: -40.01, lon: -120.0),   // about 1.1 km apart
            phone("c", 10, offset: 0, lat: -41.0, lon: -121.0)
        ])
        let between = timeline.location(at: base.addingTimeInterval(0.5 * h))
        XCTAssertEqual(between?.method, .interpolated)
        XCTAssertEqual(between?.latitude ?? 0, -40.005, accuracy: 0.0001)
        // 20 min after the last photo of a far-apart pair: nearest.
        let near = timeline.location(at: base.addingTimeInterval(10 * h + 1_200))
        XCTAssertEqual(near?.method, .nearest)
        XCTAssertEqual(near?.latitude, -41.0)
        // 4 h from any phone photo: nothing.
        XCTAssertNil(timeline.location(at: base.addingTimeInterval(5 * h)))
        // Pair farther than 5 km apart: no interpolation; 45 min from both: nothing.
        let far = TravelTimeline(samples: [phone("a", 0, offset: 0, lat: -40, lon: -120), phone("b", 1.5, offset: 0, lat: -40.2, lon: -120)])
        XCTAssertNil(far.location(at: base.addingTimeInterval(0.75 * h)))
    }

    func testWrongOrMissingPhoneLocationIsIgnoredForPlacesButKeptForZones() {
        let broken = PhoneSample(id: "zero", instant: base, latitude: 0, longitude: 0, offsetSeconds: 3600, source: .exifOffset)
        let none = PhoneSample(id: "none", instant: base.addingTimeInterval(h), offsetSeconds: 3600, source: .exifOffset)
        XCTAssertFalse(broken.hasValidLocation)
        let timeline = TravelTimeline(samples: [broken, none])
        XCTAssertNil(timeline.location(at: base))
        XCTAssertEqual(timeline.zone(at: base.addingTimeInterval(0.5 * h)).offsetSeconds, 3600)
    }

    func testExistingLocationIsNeverReplaced() {
        let timeline = TravelTimeline(samples: [phone("a", 0, offset: 0)])
        let item = TravelItem(id: "x", isPhone: true, currentDate: base, hasLocation: true)
        let plan = TravelFixPlanner.plan(items: [item], timeline: timeline, clocks: [:], options: TravelOptions())
        XCTAssertTrue(plan.changes.isEmpty)
    }

    func testLocationAddingCanBeTurnedOffSeparately() {
        let timeline = TravelTimeline(samples: [phone("a", 0, offset: 0)])
        let item = TravelItem(id: "x", cameraKey: "sony", cameraClock: base, currentDate: base.addingTimeInterval(h), hasLocation: false)
        let plan = TravelFixPlanner.plan(items: [item], timeline: timeline, clocks: ["sony": clock("sony", offset: 0)],
                                         options: TravelOptions(fixTimes: true, addLocations: false))
        XCTAssertEqual(plan.timeMoves, 1)
        XCTAssertEqual(plan.locationsAdded, 0)
    }

    func testUnknownCameraOnlyWhenPlaceDoesNotDependOnItsZone() {
        // Stationary all day: every plausible clock zone lands on the same place.
        let still = TravelTimeline(samples: (0..<30).map { phone("s\($0)", Double($0), offset: 0) })
        let stillItem = TravelItem(id: "u", currentDate: base.addingTimeInterval(12 * h), hasLocation: false)
        let stillPlan = TravelFixPlanner.plan(items: [stillItem], timeline: still, clocks: [:], options: TravelOptions())
        XCTAssertEqual(stillPlan.locationsAdded, 1)
        // Moving 0.1° (about 11 km) an hour: other zones give other places.
        let moving = TravelTimeline(samples: (0..<30).map { phone("m\($0)", Double($0), offset: 0, lat: -40 - Double($0) * 0.1) })
        let movingPlan = TravelFixPlanner.plan(items: [stillItem], timeline: moving, clocks: [:], options: TravelOptions())
        XCTAssertEqual(movingPlan.locationsAdded, 0)
        XCTAssertEqual(movingPlan.undecided.first?.reason, .dependsOnCameraZone)
        // An iPhone photo without a location uses its own (true) date.
        let phoneItem = TravelItem(id: "p", isPhone: true, currentDate: base.addingTimeInterval(12 * h), hasLocation: false)
        XCTAssertEqual(TravelFixPlanner.plan(items: [phoneItem], timeline: moving, clocks: [:], options: TravelOptions()).locationsAdded, 1)
    }

    // MARK: Idempotence, undo, redo

    func testRunningTwiceChangesNothing() {
        let timeline = TravelTimeline(samples: [phone("a", 0, offset: 7 * 3600)])
        let reading = base.addingTimeInterval(600)
        let clocks = ["sony": clock("sony", offset: 0)]
        let before = TravelItem(id: "x", cameraKey: "sony", cameraClock: reading, currentDate: reading.addingTimeInterval(-7 * h),
                                hasLocation: false)
        let first = TravelFixPlanner.plan(items: [before], timeline: timeline, clocks: clocks, options: TravelOptions())
        XCTAssertEqual(first.timeMoves, 1)
        XCTAssertEqual(first.locationsAdded, 1)
        XCTAssertEqual(first.mainShift?.seconds, 7 * h)
        let change = first.changes[0]
        let after = TravelItem(id: "x", cameraKey: "sony", cameraClock: reading, currentDate: change.newDate, hasLocation: true)
        XCTAssertTrue(TravelFixPlanner.plan(items: [after], timeline: timeline, clocks: clocks, options: TravelOptions()).changes.isEmpty)
    }

    func testUndoAndRedoTouchOnlyWhatIsUnchanged() {
        let run = TravelRun(id: "r1", appliedAt: base, scopeTitle: "Synthetic", items: [
            TravelItemRecord(assetID: "a", previousDate: base, appliedDate: base.addingTimeInterval(h), addedToAlbum: false),
            TravelItemRecord(assetID: "b", previousDate: nil, appliedDate: nil, latitude: lat, longitude: lon, radiusMetres: 500,
                             addedToAlbum: true),
            TravelItemRecord(assetID: "c", previousDate: base, appliedDate: base.addingTimeInterval(h), addedToAlbum: false),
            TravelItemRecord(assetID: "gone", previousDate: base, appliedDate: base.addingTimeInterval(h), addedToAlbum: false)
        ])
        let current: [String: MetadataAssetState] = [
            "a": MetadataAssetState(creationDate: base.addingTimeInterval(h)),
            "b": MetadataAssetState(creationDate: base, latitude: lat, longitude: lon),
            "c": MetadataAssetState(creationDate: base.addingTimeInterval(5 * h))  // changed since
        ]
        let undo = TravelUndoPlanner.undoPlan(run, current: current)
        XCTAssertEqual(undo.setDates, ["a": base])
        XCTAssertEqual(undo.setLocations.keys.sorted(), ["b"])
        XCTAssertEqual(undo.setLocations["b"] ?? nil, nil)
        XCTAssertEqual(undo.albumAssets, ["b"])
        XCTAssertEqual(undo.missing, 1)
        XCTAssertEqual(undo.changedSince, 1)

        let undone: [String: MetadataAssetState] = [
            "a": MetadataAssetState(creationDate: base),
            "b": MetadataAssetState(creationDate: base),
            "c": MetadataAssetState(creationDate: base.addingTimeInterval(5 * h))
        ]
        let redo = TravelUndoPlanner.redoPlan(run, current: undone)
        XCTAssertEqual(redo.setDates, ["a": base.addingTimeInterval(h)])
        XCTAssertEqual((redo.setLocations["b"] ?? nil)?.latitude, lat)
        XCTAssertEqual(redo.changedSince, 1)
    }

    func testRunsAndProgressPersist() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("travel-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TravelChangeStore(directory: directory)
        let run = TravelRun(id: "r1", appliedAt: base, scopeTitle: "Synthetic", items: [
            TravelItemRecord(assetID: "b", latitude: lat, longitude: lon, radiusMetres: 300, addedToAlbum: true)
        ])
        store.save(run)
        var progress = TravelLibraryProgress()
        progress.writtenYears[2030] = "r1"
        progress.emptyYears.insert(2029)
        store.saveProgress(progress)

        let reopened = TravelChangeStore(directory: directory)
        XCTAssertEqual(reopened.runs(), [run])
        XCTAssertEqual(reopened.approximateLocationIDs(), ["b"])
        XCTAssertTrue(reopened.progress().isDone(2030))
        XCTAssertTrue(reopened.progress().isDone(2029))
        reopened.setState("r1", .undone)
        XCTAssertEqual(TravelChangeStore(directory: directory).runs().first?.state, .undone)
        XCTAssertTrue(TravelChangeStore(directory: directory).approximateLocationIDs().isEmpty)
    }

    func testUnreadableRunsFileIsNeverOverwritten() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("travel-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("runs.json")
        try Data("not json".utf8).write(to: url)
        TravelChangeStore(directory: directory).save(TravelRun(scopeTitle: "x", items: []))
        XCTAssertEqual(try Data(contentsOf: url), Data("not json".utf8))
    }

    // MARK: Sampling

    func testSamplingReadsFewPhotosAndPinsTheChange() {
        // 200 phone photos 10 min apart; the zone changes after photo 120.
        var samples = (0..<200).map { i in phone("p\(i)", Double(i) / 6, offset: nil) }
        var reads = 0
        TravelZoneSampling.resolve(&samples) { sample in
            reads += 1
            let index = Int(sample.id.dropFirst())!
            return (index <= 120 ? 0 : 3600, .exifOffset)
        }
        XCTAssertLessThan(reads, 40)
        let timeline = TravelTimeline(samples: samples)
        XCTAssertEqual(timeline.zone(at: samples[120].instant).offsetSeconds, 0)
        XCTAssertEqual(timeline.zone(at: samples[121].instant).offsetSeconds, 3600)
    }

    func testUnreadablePhotosFallBackToApproximateLongitude() {
        var samples = [phone("p", 0, offset: nil, lon: -120)]
        TravelZoneSampling.resolve(&samples) { _ in nil }
        XCTAssertEqual(samples[0].offsetSeconds, -8 * 3600)
        XCTAssertEqual(samples[0].source, .estimated)
    }

    // MARK: Words and steps

    func testSummaryWording() {
        var plan = TravelPlan(total: 412)
        for i in 0..<380 {
            plan.changes.append(TravelChange(id: "\(i)", previousDate: base, newDate: base.addingTimeInterval(7 * h),
                                             localOffsetSeconds: nil, localOffsetApproximate: false,
                                             location: i < 300 ? TravelApproxLocation(latitude: lat, longitude: lon, radiusMetres: 200,
                                                                                      method: .nearest, timeGap: 0) : nil))
        }
        for i in 380..<395 {
            plan.changes.append(TravelChange(id: "\(i)", previousDate: base, newDate: nil, localOffsetSeconds: nil,
                                             localOffsetApproximate: false,
                                             location: TravelApproxLocation(latitude: lat, longitude: lon, radiusMetres: 200,
                                                                            method: .nearest, timeGap: 0)))
        }
        XCTAssertEqual(TravelFixPlanner.summary(plan), "412 photos: 380 move +7 h to match iPhone photos; 315 get an approximate location.")
        XCTAssertEqual(TravelFixPlanner.shiftText(-5.5 * h), "\u{2212}5 h 30 min")
        XCTAssertEqual(TravelFixPlanner.buttonLabel(plan), "Change 395 Photos")
    }

    func testMetadataFieldsSayApproximate() {
        let fields = TravelMetadataFields.exif(localClock: base, offsetSeconds: 19_800)
        XCTAssertEqual(fields["OffsetTimeOriginal"], "+05:30")
        XCTAssertEqual(fields["DateTimeOriginal"]?.count, 19)
        let gps = TravelMetadataFields.gps(TravelApproxLocation(latitude: lat, longitude: lon, radiusMetres: 812.4, method: .nearest, timeGap: 0))
        XCTAssertEqual(gps["LatitudeRef"] as? String, "S")
        XCTAssertEqual(gps["LongitudeRef"] as? String, "W")
        XCTAssertEqual(gps["HPositioningError"] as? Double, 812)
        XCTAssertEqual(gps["ProcessingMethod"] as? String, TravelMetadataFields.processingMethod)
    }

    func testImportStepComesFirstOnlyWhenOn() {
        XCTAssertEqual(ImportNextStep.steps(cardIsFolder: false, canEditPhotos: true, travelStep: true).first, .fixTravelTimes)
        XCTAssertFalse(ImportNextStep.steps(cardIsFolder: false, canEditPhotos: true).contains(.fixTravelTimes))
        XCTAssertFalse(ImportNextStep.steps(cardIsFolder: false, canEditPhotos: false, travelStep: true).contains(.fixTravelTimes))
    }

    func testAutoStepNeedsAConfirmedClock() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "travel-tests-\(UUID().uuidString)"))
        XCTAssertFalse(TravelSettings.autoStepOn(defaults))
        TravelSettings.save(clock("sony", offset: 0, confirmed: false), defaults)
        XCTAssertFalse(TravelSettings.autoStepOn(defaults))
        TravelSettings.save(clock("sony", offset: 0, confirmed: true), defaults)
        XCTAssertTrue(TravelSettings.autoStepOn(defaults))
        defaults.set(false, forKey: TravelSettings.autoStepKey)
        XCTAssertFalse(TravelSettings.autoStepOn(defaults))
    }
}
