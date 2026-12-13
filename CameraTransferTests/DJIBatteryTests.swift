import XCTest
@testable import CameraTransfer

/// DJI battery values reach CameraBatteryStore only when the camera really sent one.
final class DJIBatteryTests: XCTestCase {

    func testThrottleRecordsChangesAndRefreshes() {
        var throttle = DJIBatteryThrottle()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(throttle.shouldRecord(path: "a", percent: 80, now: t0))
        XCTAssertFalse(throttle.shouldRecord(path: "a", percent: 80, now: t0.addingTimeInterval(1)), "repeated push skipped")
        XCTAssertTrue(throttle.shouldRecord(path: "a", percent: 79, now: t0.addingTimeInterval(2)), "change recorded at once")
        XCTAssertTrue(throttle.shouldRecord(path: "b", percent: 79, now: t0.addingTimeInterval(3)), "other path recorded")
        XCTAssertTrue(throttle.shouldRecord(path: "a", percent: 79, now: t0.addingTimeInterval(2 + DJIBatteryThrottle.refreshInterval)),
                      "refreshed well inside the 2-minute staleness window")
        XCTAssertLessThan(DJIBatteryThrottle.refreshInterval, CameraBatteryStore.defaultStaleAfter)
        throttle.reset()
        XCTAssertTrue(throttle.shouldRecord(path: "a", percent: 79, now: t0.addingTimeInterval(40)))
    }

    func testRawTexts() {
        XCTAssertEqual(DJIBatteryText.raw(DJIBatteryPush(percent: 95, millivolts: 4310, milliamps: -383)),
                       "byte 20 = 0x5F, 4310 mV, -383 mA")
        XCTAssertEqual(DJIBatteryText.raw(statusByte: 0xFF), "byte 37 = 0xFF")
    }

    func testRemoteStatusBatteryByteIsNeverClamped() {
        var payload = [UInt8](repeating: 0, count: 38)
        payload[37] = 0xFF
        let status = DJIRemoteStatus.parse(payload)
        XCTAssertNil(status?.batteryPercent, "out of range is unknown, not 100")
        XCTAssertEqual(status?.batteryByte, 0xFF)
        let short = DJIRemoteStatus.parse([UInt8](repeating: 0, count: 37))
        XCTAssertNil(short?.batteryPercent, "the Action 6 may omit the battery byte")
        XCTAssertNil(short?.batteryByte)
    }

    @MainActor
    func testDJIBatteryIsUnknownUntilReported() {
        let store = CameraBatteryStore()
        let status = store.status(for: .djiAction6)
        XCTAssertNil(status.reading)
        XCTAssertEqual(status.placeholderText, "Not reported by the camera yet")
        XCTAssertEqual(DJIRemoteCard.batteryText(status), "—")
        XCTAssertEqual(store.policyReading(for: .djiAction6), .unknown)

        store.setLink(.bluetooth, connected: true, camera: .djiAction6)
        store.update(camera: .djiAction6, reading: BatteryReading(percent: 64, source: .statusPush, raw: "byte 20 = 0x40",
                                                                  detail: "DJI battery push 0x0D/0x02 over Bluetooth"))
        XCTAssertEqual(store.policyReading(for: .djiAction6), .percent(64))
        XCTAssertEqual(DJIRemoteCard.batteryText(store.status(for: .djiAction6)), "64%")
        XCTAssertEqual(store.status(for: .djiAction6).connection, .connected)

        store.setLink(.bluetooth, connected: false, camera: .djiAction6)
        XCTAssertEqual(store.policyReading(for: .djiAction6), .unknown, "link down: no longer current")
        XCTAssertEqual(DJIRemoteCard.batteryText(store.status(for: .djiAction6)), "64% (last known)")
    }
}
