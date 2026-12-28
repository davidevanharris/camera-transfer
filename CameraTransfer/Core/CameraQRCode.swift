import Foundation

/// Wi-Fi details decoded from a camera's QR code.
struct CameraQRCredentials: Equatable, Sendable {
    var ssid: String
    var password: String
    var bluetoothName: String?
    var bluetoothPasscode: String?
    /// "OIS1", "OIS3" or "WIFI".
    var format: String
}

/// Decodes the QR codes cameras show for phone connection.
///
/// OM System / Olympus "OIS" codes (format documented by the open-source project
/// github.com/dpolarov/olympus-view-and-delete, verified there for a TG-6 (OIS1) and an OM-1 (OIS3);
/// assumed for the OM-3 and OM-5):
/// - `OIS1,<ssid>,<password>`
/// - `OIS3,<v1>,<v2>,<ssid>,<password>,<bluetooth name>,<bluetooth passcode>`
/// Each field is obfuscated with a substitution over a 44-character alphabet: the character at
/// index i stands for the character at index (41 - i) mod 44. Characters outside the alphabet are
/// unchanged. The substitution is its own inverse.
///
/// Also accepts the standard `WIFI:T:WPA;S:<ssid>;P:<password>;;` format.
enum CameraQRCode {
    static let oisAlphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ$%*+-/.:")
    static let oisKey = 41

    static func oisSubstitute(_ text: String) -> String {
        let count = oisAlphabet.count
        return String(text.map { character -> Character in
            guard let index = oisAlphabet.firstIndex(of: character) else { return character }
            let mapped = ((oisKey - index) % count + count) % count
            return oisAlphabet[mapped]
        })
    }

    static func parse(_ payload: String) -> CameraQRCredentials? {
        let raw = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("OIS") {
            let parts = raw.components(separatedBy: ",")
            if raw.hasPrefix("OIS3,"), parts.count >= 7 {
                let ssid = oisSubstitute(parts[3])
                guard !ssid.isEmpty else { return nil }
                return CameraQRCredentials(ssid: ssid,
                                           password: oisSubstitute(parts[4]),
                                           bluetoothName: oisSubstitute(parts[5]),
                                           bluetoothPasscode: oisSubstitute(parts[6]),
                                           format: "OIS3")
            }
            if raw.hasPrefix("OIS1,"), parts.count >= 3 {
                let ssid = oisSubstitute(parts[1])
                guard !ssid.isEmpty else { return nil }
                return CameraQRCredentials(ssid: ssid, password: oisSubstitute(parts[2]), format: "OIS1")
            }
            return nil
        }
        if raw.hasPrefix("WIFI:") {
            // Fields "K:value;" with backslash escapes.
            var fields: [String: String] = [:]
            var current = ""
            var escaped = false
            var segments: [String] = []
            for character in raw.dropFirst(5) {
                if escaped {
                    current.append(character)
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == ";" {
                    segments.append(current)
                    current = ""
                } else {
                    current.append(character)
                }
            }
            for segment in segments {
                guard let colon = segment.firstIndex(of: ":") else { continue }
                fields[String(segment[..<colon])] = String(segment[segment.index(after: colon)...])
            }
            guard let ssid = fields["S"], !ssid.isEmpty else { return nil }
            return CameraQRCredentials(ssid: ssid, password: fields["P"] ?? "", format: "WIFI")
        }
        return nil
    }

    /// The log line for a scanned code. The code holds the camera's Wi-Fi password (and for OIS3 a Bluetooth
    /// passcode), and the log can be copied and shared: only the format, the network name and lengths go in.
    /// The full code stays in Troubleshooting (Keychain).
    static func logSummary(_ payload: String) -> String {
        guard let credentials = parse(payload) else {
            return "Camera QR code (unrecognised format, \(payload.count) characters): kept in Troubleshooting, not logged."
        }
        var hidden = "password hidden (\(credentials.password.count) characters)"
        if let passcode = credentials.bluetoothPasscode, !passcode.isEmpty {
            hidden += ", Bluetooth passcode hidden"
        }
        return "Camera QR code (\(credentials.format)): Wi-Fi \"\(credentials.ssid)\", \(hidden)."
    }

    /// "4F 49 53 ..." for Troubleshooting.
    static func hex(_ payload: String) -> String {
        Data(payload.utf8).map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
