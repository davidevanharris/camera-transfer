import Foundation
import CoreGraphics

/// Pure helpers for the Ricoh GR remote API (unit tested).
/// Key names and formats come from Ricoh Image Sync definitions (CursedHardware/ricoh-wireless-protocol)
/// and a browser remote verified on a GR IV with firmware 1.11 (lemonadesaltbagel/GR4-WebCam).
enum RicohRemoteParser {
    /// One setting: our kind, the props key, and the props key that lists the allowed values.
    struct Field {
        let kind: RemoteSettingKind
        let key: String
        let listKey: String
        /// Where to PUT it: "camera" for /v1/params/camera, "lens" for /v1/params/lens, nil = read-only.
        let endpoint: String?
    }

    static let fields: [Field] = [
        Field(kind: .shootingMode, key: "exposureMode", listKey: "exposureModeList", endpoint: nil),
        Field(kind: .aperture, key: "av", listKey: "avList", endpoint: "camera"),
        Field(kind: .shutterSpeed, key: "tv", listKey: "tvList", endpoint: "camera"),
        Field(kind: .iso, key: "sv", listKey: "svList", endpoint: "camera"),
        Field(kind: .exposureCompensation, key: "xv", listKey: "xvList", endpoint: "camera"),
        Field(kind: .whiteBalance, key: "WBMode", listKey: "WBModeList", endpoint: "camera"),
        Field(kind: .focusMode, key: "focusSetting", listKey: "focusSettingList", endpoint: "lens"),
        Field(kind: .driveMode, key: "shootMode", listKey: "shootModeList", endpoint: "camera"),
    ]

    struct ParsedSettings: Equatable {
        var settings: [RemoteSetting]
        /// Display value -> raw camera value, per setting.
        var rawValues: [RemoteSettingKind: [String: String]]
        var batteryPercent: Int?
        var isMovieMode: Bool
        var isRecording: Bool
    }

    /// Throws when the reply carries an `errCode` other than 200. The camera can answer HTTP 200 with an error inside.
    static func checkError(_ data: Data) throws {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let code = RicohParser.intValue(root["errCode"]), code != 200 {
            let message = (root["errMsg"] as? String) ?? "error \(code)"
            throw RemoteError.rejected(message)
        }
    }

    static func parseSettings(fromProps data: Data) throws -> ParsedSettings {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RemoteError.protocolError("props is not a JSON object")
        }
        let mode = (root["exposureMode"] as? String)?.uppercased() ?? ""
        var settings: [RemoteSetting] = []
        var raw: [RemoteSettingKind: [String: String]] = [:]
        for field in fields {
            guard let current = stringValue(root[field.key]) else { continue }
            let rawOptions = (root[field.listKey] as? [Any])?.compactMap(stringValue) ?? []
            var map: [String: String] = [:]
            var options: [String] = []
            for option in rawOptions {
                let shown = display(field.kind, option)
                map[shown] = option
                options.append(shown)
            }
            let shownCurrent = display(field.kind, current)
            map[shownCurrent] = current
            raw[field.kind] = map
            settings.append(RemoteSetting(kind: field.kind,
                                          value: shownCurrent,
                                          options: options,
                                          isWritable: field.endpoint != nil && isWritable(field.kind, mode: mode) && !options.isEmpty))
        }
        let capture = (root["captureMode"] as? String)?.lowercased()
        let stateMovie = (root["stateMovie"] as? String)?.lowercased()
        return ParsedSettings(settings: settings,
                              rawValues: raw,
                              batteryPercent: RicohParser.parseDeviceInfo(fromProps: data)?.batteryPercent,
                              isMovieMode: capture == "movie",
                              isRecording: capture == "movie" && stateMovie == "busy")
    }

    /// Aperture and shutter speed follow the mode dial on the GR IV.
    static func isWritable(_ kind: RemoteSettingKind, mode: String) -> Bool {
        switch kind {
        case .aperture:
            return mode.isEmpty || ["AV", "M", "TAV"].contains(mode)
        case .shutterSpeed:
            return mode.isEmpty || ["TV", "M", "TAV"].contains(mode)
        case .iso:
            return mode != "AUTO"
        default:
            return true
        }
    }

    /// Camera value -> what we show. "2.8" -> "F2.8", "1.250" -> "1/250", "4.10" -> "0.4s", "2.1" -> "2s",
    /// "auto" -> "ISO Auto", "400" -> "ISO 400". Exposure compensation and the rest are shown as sent.
    static func display(_ kind: RemoteSettingKind, _ raw: String) -> String {
        switch kind {
        case .aperture:
            return "F" + raw
        case .shutterSpeed:
            let parts = raw.split(separator: ".")
            guard parts.count == 2, let top = Double(parts[0]), let bottom = Double(parts[1]), bottom > 0 else { return raw }
            if top == 1 && bottom > 1 { return "1/\(parts[1])" }
            let seconds = top / bottom
            if seconds == seconds.rounded() { return "\(Int(seconds))s" }
            return String(format: "%.1fs", seconds)
        case .iso:
            return raw.lowercased() == "auto" ? "ISO Auto" : "ISO \(raw)"
        default:
            return raw
        }
    }

    /// Form body for /v1/params/*. The camera does not URL-decode bodies, so values are sent exactly as given.
    static func formBody(_ pairs: [(String, String)]) -> Data {
        Data(pairs.map { "\($0.0)=\($0.1)" }.joined(separator: "&").utf8)
    }

    /// Live view coordinates -> the camera's `pos=x,y` (assumed 0-100 percent; unverified on the GR IV).
    static func position(for point: CGPoint) -> String {
        let x = Int((min(max(point.x, 0), 1) * 100).rounded())
        let y = Int((min(max(point.y, 0), 1) * 100).rounded())
        return "\(x),\(y)"
    }

    private static func stringValue(_ any: Any?) -> String? {
        if let string = any as? String { return string }
        if let number = any as? NSNumber { return number.stringValue }
        return nil
    }
}
