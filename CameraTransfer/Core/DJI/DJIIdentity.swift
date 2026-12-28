import Foundation

/// How this install identifies itself to the camera. Created once and kept in UserDefaults, so the
/// camera's remembered approval stays valid (a new identity would ask for confirmation every time
/// and take a new pairing slot on the camera).
///
/// iOS does not expose the phone's Bluetooth MAC address, and CoreBluetooth only gives a per-app
/// UUID for the camera. The R SDK connection request has a MAC field (DJI's demo fills in a fixed
/// example MAC), so, like osmo-sync, the app makes up a random, locally administered unicast MAC
/// and a random non-zero device id once per install. The camera remembers the remote by these.
struct DJIRemoteIdentity: Equatable, Sendable {
    let deviceID: UInt32
    let mac: [UInt8]

    var macText: String { mac.map { String(format: "%02X", $0) }.joined(separator: ":") }

    static func random<G: RandomNumberGenerator>(using generator: inout G) -> DJIRemoteIdentity {
        var deviceID: UInt32 = 0
        while deviceID == 0 {
            deviceID = UInt32.random(in: 1...UInt32.max, using: &generator)
        }
        var mac = (0..<6).map { _ in UInt8.random(in: 0...255, using: &generator) }
        mac[0] = (mac[0] & 0xFC) | 0x02   // locally administered, unicast
        return DJIRemoteIdentity(deviceID: deviceID, mac: mac)
    }
}

enum DJIIdentityStore {
    static let identifierKey = "djiPairingIdentifier"
    static let remoteDeviceIDKey = "djiRemoteDeviceID"
    static let remoteMACKey = "djiRemoteMAC"
    /// The camera accepted this remote once (later connections use verify mode 0, no prompt).
    static let remoteKnownKey = "djiRemoteKnown"
    /// The media path paired once (SetPairingPIN answered "paired").
    static let mediaPairedKey = "djiMediaPaired"
    /// Use the identifier other third-party apps send instead of this install's own (fallback).
    static let useSharedIdentifierKey = "djiUseSharedIdentifier"

    /// A 32-character identifier in the shape DJI apps use: a UUID with its last group cut to 8.
    static func makeIdentifier(from uuid: UUID) -> String {
        String(uuid.uuidString.lowercased().prefix(32))
    }

    static func pairingIdentifier(_ defaults: UserDefaults = .standard) -> String {
        if defaults.bool(forKey: useSharedIdentifierKey) {
            return DJIMediaBLE.sharedIdentifier
        }
        if let existing = defaults.string(forKey: identifierKey), existing.count == 32 {
            return existing
        }
        let fresh = makeIdentifier(from: UUID())
        defaults.set(fresh, forKey: identifierKey)
        return fresh
    }

    static func remoteIdentity(_ defaults: UserDefaults = .standard) -> DJIRemoteIdentity {
        let storedID = UInt32(truncatingIfNeeded: defaults.integer(forKey: remoteDeviceIDKey))
        if storedID != 0, let text = defaults.string(forKey: remoteMACKey),
           let mac = DJIBytes.bytes(hex: text), mac.count == 6 {
            return DJIRemoteIdentity(deviceID: storedID, mac: mac)
        }
        var generator = SystemRandomNumberGenerator()
        let identity = DJIRemoteIdentity.random(using: &generator)
        defaults.set(Int(identity.deviceID), forKey: remoteDeviceIDKey)
        defaults.set(identity.mac.map { String(format: "%02x", $0) }.joined(), forKey: remoteMACKey)
        return identity
    }

    static func isRemoteKnown(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: remoteKnownKey)
    }

    static func setRemoteKnown(_ known: Bool, _ defaults: UserDefaults = .standard) {
        defaults.set(known, forKey: remoteKnownKey)
    }

    static func isMediaPaired(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: mediaPairedKey)
    }

    static func setMediaPaired(_ paired: Bool, _ defaults: UserDefaults = .standard) {
        defaults.set(paired, forKey: mediaPairedKey)
        // Paired (again): an earlier failed join no longer holds Auto-Transfer back.
        if paired { CameraWiFiJoinFailures.set(.djiAction6, failed: false, defaults) }
    }
}
