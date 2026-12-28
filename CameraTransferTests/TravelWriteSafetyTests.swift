import XCTest
import CoreLocation
@testable import CameraTransfer

/// Fix Times, Add Locations and Match Locations never write what they could not undo, never pass on a
/// broken or estimated location, and say when Photos refused part of an undo. Synthetic data only.
final class TravelWriteSafetyTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_700_000_000)
    // Open ocean, South Pacific.
    private let lat = -40.0, lon = -120.0

    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("travel-safety-\(UUID().uuidString)", isDirectory: true)
    }

    func testSaveReportsWhenTheUndoRecordCannotBeKept() throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("[{\"bad\":1}]".utf8).write(to: directory.appendingPathComponent("runs.json"))
        let store = TravelChangeStore(directory: directory)
        XCTAssertFalse(store.save(TravelRun(scopeTitle: "x", items: [])), "an unkept record must stop the write to Photos")
        XCTAssertTrue(TravelChangeStore(directory: tempDirectory()).save(TravelRun(scopeTitle: "x", items: [])))
    }

    func testEstimatedLocationsAreNeverTimelineSamples() {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TravelChangeStore(directory: directory)
        store.save(TravelRun(id: "r1", appliedAt: base, scopeTitle: "Synthetic", items: [
            TravelItemRecord(assetID: "estimated", latitude: lat, longitude: lon, radiusMetres: 900, addedToAlbum: false)
        ]))
        let excluded = TravelPhotoLibrary.notTimelineSamples(linked: ["imported"], store: store)
        XCTAssertEqual(excluded, ["imported", "estimated"])
    }

    func testPartlyRefusedUndoSaysSoAndKeepsTheRunUndoable() {
        XCTAssertEqual(TravelUndoPlanner.finalState(undo: true, failed: 100, previous: .applied), .applied)
        XCTAssertEqual(TravelUndoPlanner.finalState(undo: true, failed: 0, previous: .applied), .undone)
        XCTAssertEqual(TravelUndoPlanner.finalState(undo: false, failed: 3, previous: .undone), .undone)
        let text = TravelUndoPlanner.outcome(undo: true, restored: 300, failed: 100, plan: TravelUndoPlanner.Plan())
        XCTAssertTrue(text.contains("100 photos"), text)
        XCTAssertTrue(text.contains("still have the change"), text)
    }

    func testMatchLocationsNeverPassesOnABrokenFix() {
        let photo = (id: "c", date: base)
        let broken = LocationMatcher.match(photos: [photo], phone: [LocationPoint(date: base.addingTimeInterval(180), latitude: 0, longitude: 0)])
        XCTAssertTrue(broken.groups.isEmpty)
        XCTAssertEqual(broken.unmatched, 1)
        let nan = LocationMatcher.match(photos: [photo], phone: [LocationPoint(date: base, latitude: .nan, longitude: lon)])
        XCTAssertTrue(nan.groups.isEmpty)
        // A good fix a little further away is still used.
        let good = LocationMatcher.match(photos: [photo], phone: [
            LocationPoint(date: base.addingTimeInterval(60), latitude: 0, longitude: 0),
            LocationPoint(date: base.addingTimeInterval(300), latitude: lat, longitude: lon)
        ])
        XCTAssertEqual(good.groups.first?.matches.first?.point.latitude, lat)
    }

    func testMatchedLocationIsWrittenAsApproximate() throws {
        let result = LocationMatcher.match(photos: [(id: "c", date: base)],
                                           phone: [LocationPoint(date: base.addingTimeInterval(60), latitude: lat, longitude: lon)])
        let group = try XCTUnwrap(result.groups.first)
        let location = LocationMatcher.clLocation(for: group.matches[0].point, in: group)
        XCTAssertGreaterThanOrEqual(location.horizontalAccuracy, LocationMatcher.minimumRadiusMetres)
        XCTAssertEqual(location.coordinate.latitude, lat)
        XCTAssertEqual(location.coordinate.longitude, lon)
    }
}

/// A camera clock that follows daylight saving shows one hour twice in autumn and skips one in spring.
final class TravelDaylightSavingTests: XCTestCase {
    /// The camera's reading as the app stores it: wall-clock figures in a UTC date.
    private func reading(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return utc.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    private let clock = CameraHomeClock(cameraKey: "cam", zoneIdentifier: "America/New_York", followsDaylightSaving: true,
                                        fixedOffsetSeconds: -18_000, confirmed: true)

    func testTheRepeatedAndSkippedHoursAreAmbiguous() {
        XCTAssertTrue(clock.isAmbiguous(reading(2025, 11, 2, 1, 30)), "01:30 happened twice that night")
        XCTAssertTrue(clock.isAmbiguous(reading(2025, 3, 9, 2, 30)), "02:30 never happened that night")
        XCTAssertFalse(clock.isAmbiguous(reading(2025, 11, 2, 3, 30)))
        XCTAssertFalse(clock.isAmbiguous(reading(2025, 7, 4, 12, 0)))
        let fixed = CameraHomeClock(cameraKey: "cam", zoneIdentifier: "UTC", fixedOffsetSeconds: 3600, confirmed: true)
        XCTAssertFalse(fixed.isAmbiguous(reading(2025, 11, 2, 1, 30)))
    }

    func testAPhotoFromTheRepeatedHourIsNeverMovedByAGuess() {
        let item = TravelItem(id: "x", cameraKey: "cam", cameraClock: reading(2025, 11, 2, 1, 30),
                              currentDate: reading(2025, 11, 2, 9, 0), hasLocation: true)
        let plan = TravelFixPlanner.plan(items: [item], timeline: TravelTimeline(samples: []), clocks: ["cam": clock],
                                         options: TravelOptions())
        XCTAssertTrue(plan.changes.isEmpty, "the photo could be written an hour early")
        XCTAssertEqual(plan.undecided.first?.reason, .clockHourRepeatedOrSkipped)
    }
}
