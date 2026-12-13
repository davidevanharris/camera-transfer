import XCTest
@testable import CameraTransfer

final class CameraBatteryTests: XCTestCase {

    private typealias V = CameraBatteryDecoding.RicohBLEValue

    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_000_000)
    }

    // MARK: Ricoh Bluetooth Battery Level (875FC41D)

    func testRicohBatteryLevelDecoding() {
        XCTAssertEqual(CameraBatteryDecoding.ricohBatteryLevel(Data([0x64, 0x00])),
                       V(percent: 100, externalPower: false))
        XCTAssertEqual(CameraBatteryDecoding.ricohBatteryLevel(Data([0x50, 0x01])),
                       V(percent: 80, externalPower: true), "byte 1 = 1: AC adapter")
        XCTAssertEqual(CameraBatteryDecoding.ricohBatteryLevel(Data([0x32])),
                       V(percent: 50, externalPower: nil), "1-byte form has no power source")
        XCTAssertEqual(CameraBatteryDecoding.ricohBatteryLevel(Data([0x40, 0x07])),
                       V(percent: 64, externalPower: nil), "unknown power-source value")
        XCTAssertNil(CameraBatteryDecoding.ricohBatteryLevel(Data()))
    }

    func testRicohBatteryLevelOutOfRangeIsUnknown() {
        XCTAssertNil(CameraBatteryDecoding.ricohBatteryLevel(Data([0xFF, 0x00]))?.percent, "sint8 -1 is not a percentage")
        XCTAssertNil(CameraBatteryDecoding.ricohBatteryLevel(Data([0x80]))?.percent, "sint8 -128")
        XCTAssertNil(CameraBatteryDecoding.ricohBatteryLevel(Data([0x65]))?.percent, "101 is not clamped to 100")
    }

    func testRicohBatteryLevelLongForm() {
        var bytes: [UInt8] = [0x21, 0x01]
        bytes.append(contentsOf: [UInt8](repeating: 0xAA, count: 128))
        let decoded = CameraBatteryDecoding.ricohBatteryLevel(Data(bytes))
        XCTAssertEqual(decoded?.percent, 33)
        XCTAssertNil(decoded?.externalPower, "in the long form byte 1 is a flag, not the power source")
    }

    func testStandardBatteryLevel() {
        XCTAssertEqual(CameraBatteryDecoding.standardBatteryLevel(Data([0x2A])), 42)
        XCTAssertEqual(CameraBatteryDecoding.standardBatteryLevel(Data([0x64])), 100)
        XCTAssertNil(CameraBatteryDecoding.standardBatteryLevel(Data([0xFF])), "0xFF is unknown, never 100")
        XCTAssertNil(CameraBatteryDecoding.standardBatteryLevel(Data()))
    }

    // MARK: /v1/props "battery"

    private func props(_ json: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    func testPropsBatteryField() throws {
        let full = RicohParser.batteryField(try props(#"{"battery":100}"#))
        XCTAssertEqual(full.percent, 100)
        XCTAssertEqual(full.raw, "100")

        let absent = RicohParser.batteryField(try props(#"{"model":"RICOH GR IV"}"#))
        XCTAssertNil(absent.percent, "absent field is unknown, not 0 or 100")
        XCTAssertNil(absent.raw)

        let text = RicohParser.batteryField(try props(#"{"battery":"80"}"#))
        XCTAssertNil(text.percent, "the documented field is a number")
        XCTAssertEqual(text.raw, "\"80\"")

        XCTAssertNil(RicohParser.batteryField(try props(#"{"battery":80.5}"#)).percent)
        XCTAssertNil(RicohParser.batteryField(try props(#"{"battery":-1}"#)).percent)
        XCTAssertNil(RicohParser.batteryField(try props(#"{"battery":101}"#)).percent)
        let null = RicohParser.batteryField(try props(#"{"battery":null}"#))
        XCTAssertNil(null.percent)
        XCTAssertEqual(null.raw, "null")
        XCTAssertNil(RicohParser.batteryField(try props(#"{"batteryLevel":90}"#)).percent, "other keys are not guessed")
    }

    // MARK: Reading model

    func testReadingRejectsOutOfRangePercent() {
        XCTAssertNil(BatteryReading(percent: 150, source: .wifiAPI, raw: "150").percent)
        XCTAssertFalse(BatteryReading(source: .wifiAPI, raw: "(no battery field)").hasValue)
        XCTAssertEqual(BatteryReading(source: .wifiAPI, raw: "x").valueText, "—")
        XCTAssertEqual(BatteryReading(level: .twoThirds, source: .statusPush, raw: "2").valueText, "2/3")
        XCTAssertEqual(BatteryReading(level: .full, source: .statusPush, raw: "3").comparablePercent, 67,
                       "a coarse step counts as the bottom of the step")
    }

    func testAgeText() {
        let now = Date(timeIntervalSince1970: 10_000)
        XCTAssertEqual(BatteryAge.text(since: now.addingTimeInterval(-20), now: now), "just now")
        XCTAssertEqual(BatteryAge.text(since: now.addingTimeInterval(-300), now: now), "5 min ago")
        XCTAssertEqual(BatteryAge.text(since: now.addingTimeInterval(-7_200), now: now), "2 h ago")
        XCTAssertEqual(BatteryAge.text(since: now.addingTimeInterval(-3 * 86_400), now: now), "3 d ago")
    }

    // MARK: State: staleness

    func testReadingGoesStaleAfterInterval() {
        let t0 = Date(timeIntervalSince1970: 0)
        var state = CameraBatteryState()
        state.setLink(.wifi, connected: true, now: t0)
        state.record(BatteryReading(percent: 80, source: .wifiAPI, raw: "80", date: t0))

        let fresh = state.preferred(now: t0.addingTimeInterval(60), staleAfter: 120)
        XCTAssertEqual(fresh.reading?.percent, 80)
        XCTAssertFalse(fresh.isStale)
        XCTAssertEqual(state.policyReading(now: t0.addingTimeInterval(60), staleAfter: 120), .percent(80))

        let old = state.preferred(now: t0.addingTimeInterval(121), staleAfter: 120)
        XCTAssertEqual(old.reading?.percent, 80, "kept as last-known value")
        XCTAssertTrue(old.isStale)
        XCTAssertEqual(state.policyReading(now: t0.addingTimeInterval(121), staleAfter: 120), .unknown)
    }

    func testDisconnectMakesReadingStale() {
        let t0 = Date(timeIntervalSince1970: 0)
        var state = CameraBatteryState()
        state.setLink(.wifi, connected: true, now: t0)
        state.record(BatteryReading(percent: 100, source: .wifiAPI, raw: "100", date: t0))
        XCTAssertEqual(state.connection(now: t0, staleAfter: 120), .connected)

        state.setLink(.wifi, connected: false, now: t0.addingTimeInterval(5))
        XCTAssertTrue(state.preferred(now: t0.addingTimeInterval(6), staleAfter: 120).isStale)
        XCTAssertEqual(state.policyReading(now: t0.addingTimeInterval(6), staleAfter: 120), .unknown)
        XCTAssertEqual(state.connection(now: t0.addingTimeInterval(6), staleAfter: 120), .lastSeen(t0.addingTimeInterval(5)))
    }

    func testBluetoothLinkKeepsReadingCurrentWithoutWiFi() {
        let t0 = Date(timeIntervalSince1970: 0)
        var state = CameraBatteryState()
        state.setLink(.bluetooth, connected: true, now: t0)
        state.setLink(.wifi, connected: false, now: t0)
        state.record(BatteryReading(percent: 64, source: .bluetooth, raw: "40 00", date: t0))
        XCTAssertEqual(state.policyReading(now: t0.addingTimeInterval(30), staleAfter: 120), .percent(64))
    }

    func testCameraWithoutLinkTrackingIsConnectedWhileFresh() {
        let t0 = Date(timeIntervalSince1970: 0)
        var state = CameraBatteryState()
        state.record(BatteryReading(percent: 55, source: .statusPush, raw: "37", date: t0))
        XCTAssertEqual(state.connection(now: t0.addingTimeInterval(10), staleAfter: 120), .connected)
        XCTAssertEqual(state.connection(now: t0.addingTimeInterval(200), staleAfter: 120), .lastSeen(t0))
    }

    // MARK: State: unknown handling

    func testNoReadingIsUnknownNeverFull() {
        let state = CameraBatteryState()
        XCTAssertNil(state.preferred(now: Date(), staleAfter: 120).reading)
        XCTAssertEqual(state.policyReading(now: Date(), staleAfter: 120), .unknown)
        XCTAssertEqual(state.connection(now: Date(), staleAfter: 120), .never)
    }

    func testReadingWithoutValueClearsOnlyItsSource() {
        let t0 = Date(timeIntervalSince1970: 0)
        var state = CameraBatteryState()
        state.setLink(.bluetooth, connected: true, now: t0)
        state.record(BatteryReading(percent: 70, source: .bluetooth, raw: "46 00", date: t0))
        state.record(BatteryReading(percent: 75, source: .wifiAPI, raw: "75", date: t0))
        state.record(BatteryReading(source: .wifiAPI, raw: "(no battery field)", date: t0.addingTimeInterval(1)))
        XCTAssertNil(state.readings[.wifiAPI])
        XCTAssertEqual(state.readings[.bluetooth]?.percent, 70)
        state.record(BatteryReading(source: .bluetooth, raw: "FF 00", date: t0.addingTimeInterval(2)))
        XCTAssertEqual(state.policyReading(now: t0.addingTimeInterval(3), staleAfter: 120), .unknown)
    }

    // MARK: State: disagreement

    func testBluetoothWinsWhenSourcesDisagree() throws {
        let t0 = Date(timeIntervalSince1970: 0)
        var state = CameraBatteryState()
        state.setLink(.wifi, connected: true, now: t0)
        state.setLink(.bluetooth, connected: true, now: t0)
        state.record(BatteryReading(percent: 100, source: .wifiAPI, raw: "100", date: t0.addingTimeInterval(5)))
        state.record(BatteryReading(percent: 40, source: .bluetooth, raw: "28 00", date: t0))

        let now = t0.addingTimeInterval(10)
        XCTAssertEqual(state.preferred(now: now, staleAfter: 120).reading?.source, .bluetooth)
        XCTAssertEqual(state.policyReading(now: now, staleAfter: 120), .percent(40))
        let pair = try XCTUnwrap(state.disagreement(now: now, staleAfter: 120, margin: 10))
        XCTAssertEqual(pair.0.source, .bluetooth)
        XCTAssertEqual(pair.1.source, .wifiAPI)

        state.record(BatteryReading(percent: 45, source: .wifiAPI, raw: "45", date: now))
        XCTAssertNil(state.disagreement(now: now, staleAfter: 120, margin: 10), "within the margin")
    }

    func testFreshWiFiBeatsStaleBluetooth() {
        let t0 = Date(timeIntervalSince1970: 0)
        var state = CameraBatteryState()
        state.setLink(.wifi, connected: true, now: t0)
        state.record(BatteryReading(percent: 30, source: .bluetooth, raw: "1E 00", date: t0))
        state.record(BatteryReading(percent: 60, source: .wifiAPI, raw: "60", date: t0.addingTimeInterval(200)))
        let preferred = state.preferred(now: t0.addingTimeInterval(210), staleAfter: 120)
        XCTAssertEqual(preferred.reading?.source, .wifiAPI)
        XCTAssertFalse(preferred.isStale)
    }

    // MARK: Store and policy integration

    @MainActor
    func testStoreLogsReadsAndDisagreement() {
        let clock = Clock()
        let store = CameraBatteryStore(staleAfter: 120, clock: { clock.now })
        store.setLink(.bluetooth, connected: true, camera: .ricoh)
        store.update(camera: .ricoh, reading: BatteryReading(percent: 40, source: .bluetooth, raw: "28 00",
                                                             detail: "Battery Level 875FC41D read", date: clock.now))
        store.update(camera: .ricoh, reading: BatteryReading(percent: 100, source: .wifiAPI, raw: "100",
                                                             detail: "GET /v1/props \"battery\"", date: clock.now))
        let log = store.logLines(for: .ricoh).joined(separator: "\n")
        XCTAssertTrue(log.contains("raw 28 00 -> 40%"), log)
        XCTAssertTrue(log.contains("raw 100 -> 100%"), log)
        XCTAssertTrue(log.contains("disagree"), log)
        XCTAssertEqual(store.status(for: .ricoh).reading?.percent, 40)
        XCTAssertEqual(store.policyReading(for: .ricoh), .percent(40))
        XCTAssertTrue(store.logLines(for: .olympus).isEmpty)
    }

    @MainActor
    func testStorePolicyUsesAllowUnknownSettingForStaleValues() {
        let clock = Clock()
        let store = CameraBatteryStore(staleAfter: 120, clock: { clock.now })
        store.setLink(.wifi, connected: true, camera: .ricoh)
        store.update(camera: .ricoh, reading: BatteryReading(percent: 100, source: .wifiAPI, raw: "100", date: clock.now))

        func decide(allowUnknown: Bool) -> TransferDecision {
            TransferPolicy.evaluate(mode: .standard, phonePercent: 90, phoneCharging: false,
                                    camera: store.policyReading(for: .ricoh),
                                    allowWhenCameraBatteryUnknown: allowUnknown)
        }
        XCTAssertTrue(decide(allowUnknown: false).allowed, "fresh 100% passes")

        clock.now = clock.now.addingTimeInterval(121)
        XCTAssertEqual(store.policyReading(for: .ricoh), .unknown)
        XCTAssertFalse(decide(allowUnknown: false).allowed, "a stale 100% is unknown, not full")
        XCTAssertTrue(decide(allowUnknown: true).allowed)
        XCTAssertTrue(decide(allowUnknown: true).reason.contains("camera battery unknown"))

        clock.now = clock.now.addingTimeInterval(-121)
        store.setLink(.wifi, connected: false, camera: .ricoh)
        XCTAssertEqual(store.policyReading(for: .ricoh), .unknown, "disconnect makes it stale at once")
        XCTAssertTrue(store.status(for: .ricoh).isStale)
        XCTAssertEqual(store.status(for: .ricoh).reading?.percent, 100, "still shown as last known")
    }

    @MainActor
    func testCamerasWithoutBatteryChannel() {
        let store = CameraBatteryStore()
        XCTAssertEqual(store.status(for: .olympus).placeholderText, "Not reported by this camera")
        XCTAssertEqual(store.status(for: .om5).placeholderText, "Not reported by this camera")
        XCTAssertEqual(store.status(for: .sony).placeholderText, "Not available over FTP")
        XCTAssertNil(store.status(for: .djiAction6).reading)
        XCTAssertEqual(store.policyReading(for: .olympus), .unknown)

        store.update(camera: .djiAction6, reading: BatteryReading(percent: 77, source: .statusPush, raw: "4D"))
        XCTAssertEqual(store.status(for: .djiAction6).reading?.percent, 77)
        XCTAssertFalse(store.status(for: .djiAction6).isStale)
    }
}
