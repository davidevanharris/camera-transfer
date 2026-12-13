import Foundation

/// Decides which DJI battery pushes are recorded in CameraBatteryStore. The camera pushes its
/// battery about once a second; recording every push would flood the battery log, so a value is
/// recorded when it changes, when it arrives over a different path, or at least every
/// `refreshInterval` seconds (well inside the store's 2-minute staleness window). Pure, unit tested.
struct DJIBatteryThrottle: Equatable, Sendable {
    static let refreshInterval: TimeInterval = 30

    private var last: [String: Entry] = [:]

    private struct Entry: Equatable, Sendable {
        let percent: Int?
        let date: Date
    }

    mutating func shouldRecord(path: String, percent: Int?, now: Date) -> Bool {
        if let entry = last[path], entry.percent == percent,
           now.timeIntervalSince(entry.date) < DJIBatteryThrottle.refreshInterval,
           now >= entry.date {
            return false
        }
        last[path] = Entry(percent: percent, date: now)
        return true
    }

    mutating func reset() {
        last = [:]
    }
}

/// Text for a DJI battery reading (pure, unit tested).
enum DJIBatteryText {
    /// Raw value of a 0x0D/0x02 battery push: the level byte plus the voltage and current it carries.
    static func raw(_ push: DJIBatteryPush) -> String {
        var text = "byte 20 = " + hexByte(push.percent)
        if let mv = push.millivolts { text += ", \(mv) mV" }
        if let ma = push.milliamps { text += ", \(ma) mA" }
        return text
    }

    /// Raw value of the R SDK camera status push's battery byte (offset 37).
    static func raw(statusByte: UInt8) -> String {
        "byte 37 = " + hexByte(Int(statusByte))
    }

    private static func hexByte(_ value: Int) -> String {
        let digits = String(value, radix: 16, uppercase: true)
        return "0x" + (digits.count < 2 ? "0" + digits : digits)
    }
}

/// Every DJI battery value goes through here into CameraBatteryStore (source: status push), so the
/// status header, the Cameras list and the auto-transfer gate see the same reading as for the
/// other cameras. Nothing is recorded until the camera has really sent a value: the Action 6 may not
/// send a battery push on every link, and the R SDK status push may lack the battery byte, so the
/// battery stays "—" until then.
///
/// External power / charging is not reported: the battery push carries a current (mA) whose sign
/// convention is not documented for the Action 6, so it is shown in the raw value only.
@MainActor
enum DJIBatteryReporter {
    private static var throttle = DJIBatteryThrottle()

    /// A 0x0D/0x02 battery push (DUML), received on `path` (e.g. "Bluetooth", "Wi-Fi datalink").
    static func batteryPush(_ push: DJIBatteryPush, path: String, now: Date = Date()) {
        record(percent: push.percent, raw: DJIBatteryText.raw(push),
               detail: "DJI battery push 0x0D/0x02 over \(path)", now: now)
    }

    /// The R SDK camera status push. Its battery byte is optional (the Action 6 may not send it):
    /// nothing is recorded when the byte is absent.
    static func remoteStatus(batteryByte: UInt8?, now: Date = Date()) {
        guard let batteryByte else { return }
        let percent = Int(batteryByte)
        let detail = "R SDK camera status push over Bluetooth"
        guard (0...100).contains(percent) else {
            // Not a percentage: logged, never shown as a number, and it does not erase the value
            // of the battery push (same store source).
            if throttle.shouldRecord(path: detail, percent: nil, now: now) {
                CameraBatteryStore.shared.note(camera: .djiAction6,
                                               "\(detail): raw \(DJIBatteryText.raw(statusByte: batteryByte)) -> no usable value")
            }
            return
        }
        record(percent: percent, raw: DJIBatteryText.raw(statusByte: batteryByte), detail: detail, now: now)
    }

    private static func record(percent: Int, raw: String, detail: String, now: Date) {
        guard throttle.shouldRecord(path: detail, percent: percent, now: now) else { return }
        let reading = BatteryReading(percent: percent, source: .statusPush, raw: raw, detail: detail, date: now)
        CameraBatteryStore.shared.update(camera: .djiAction6, reading: reading)
    }

    /// The camera's Bluetooth link (remote or pairing/wake) went up or down.
    static func bluetoothLink(connected: Bool) {
        CameraBatteryStore.shared.setLink(.bluetooth, connected: connected, camera: .djiAction6)
        if !connected { throttle.reset() }
    }
}
