import XCTest
import Security
import UIKit
@testable import CameraTransfer

/// Secrets (the FTP receiver password, camera Wi-Fi QR codes) live in the Keychain, not in UserDefaults.
final class SecretStoreTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suite = "secrets-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: Migration

    func testAnOldFTPPasswordMovesToTheKeychainAndLeavesUserDefaults() {
        defaults.set("oldpass234", forKey: SettingsKey.ftpPassword)
        let memory = SecretStore.Memory()
        let store = SecretStore.inMemory(memory)
        AppDefaults.registerAndPrepare(defaults, store: store)
        XCTAssertNil(defaults.object(forKey: SettingsKey.ftpPassword), "the old plain-text copy is gone")
        XCTAssertEqual(memory.values[SettingsKey.ftpPassword], "oldpass234", "the same password, so the camera still logs in")
        XCTAssertEqual(AppDefaults.ftpPasswordValue(defaults, store: store), "oldpass234")
    }

    func testAFailedKeychainWriteKeepsTheOldValueAndTheAppWorking() {
        defaults.set("oldpass234", forKey: SettingsKey.ftpPassword)
        let memory = SecretStore.Memory(failWrites: true)
        let store = SecretStore.inMemory(memory)
        AppDefaults.registerAndPrepare(defaults, store: store)
        XCTAssertEqual(defaults.string(forKey: SettingsKey.ftpPassword), "oldpass234", "kept until the Keychain holds it")
        XCTAssertEqual(AppDefaults.ftpPasswordValue(defaults, store: store), "oldpass234")

        // A later launch where the Keychain works finishes the move.
        memory.failWrites = false
        AppDefaults.registerAndPrepare(defaults, store: store)
        XCTAssertNil(defaults.object(forKey: SettingsKey.ftpPassword))
        XCTAssertEqual(AppDefaults.ftpPasswordValue(defaults, store: store), "oldpass234")
    }

    func testANewInstallGetsAPasswordInTheKeychainOnly() {
        let memory = SecretStore.Memory()
        let store = SecretStore.inMemory(memory)
        AppDefaults.registerAndPrepare(defaults, store: store)
        let password = AppDefaults.ftpPasswordValue(defaults, store: store)
        XCTAssertEqual(password.count, 10)
        XCTAssertEqual(memory.values[SettingsKey.ftpPassword], password)
        XCTAssertNil(defaults.object(forKey: SettingsKey.ftpPassword))
        // Launching again keeps it.
        AppDefaults.registerAndPrepare(defaults, store: store)
        XCTAssertEqual(AppDefaults.ftpPasswordValue(defaults, store: store), password)
    }

    /// As before: a password cleared in Settings gets a new one at the next launch.
    func testAnEmptyPasswordIsReplacedAtLaunch() {
        let memory = SecretStore.Memory([SettingsKey.ftpPassword: ""])
        let store = SecretStore.inMemory(memory)
        AppDefaults.registerAndPrepare(defaults, store: store)
        XCTAssertEqual(AppDefaults.ftpPasswordValue(defaults, store: store).count, 10)
    }

    /// Before the first unlock the Keychain cannot be read: that is not "no password", and the saved one
    /// must not be replaced (the camera would stop logging in).
    func testAnUnreadableKeychainDoesNotReplaceThePassword() {
        let memory = SecretStore.Memory([SettingsKey.ftpPassword: "keepme2345"], failReads: true)
        let store = SecretStore.inMemory(memory)
        AppDefaults.registerAndPrepare(defaults, store: store)
        XCTAssertEqual(memory.values[SettingsKey.ftpPassword], "keepme2345")
        XCTAssertNil(defaults.object(forKey: SettingsKey.ftpPassword))
    }

    func testCameraQRCodesMoveToTheKeychain() {
        let key = SettingsKey.cameraQRPayload(.om5)
        XCTAssertEqual(key, "lastCameraQRPayload.\(CameraModel.om5.rawValue)", "the key earlier versions used")
        defaults.set("WIFI:S:CAM-TEST;T:WPA;P:12345678;;", forKey: key)
        let memory = SecretStore.Memory()
        let store = SecretStore.inMemory(memory)
        AppDefaults.registerAndPrepare(defaults, store: store)
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertEqual(MigratingSecret(key: key).value(defaults: defaults, store: store), "WIFI:S:CAM-TEST;T:WPA;P:12345678;;")
    }

    func testSettingASecretFallsBackToUserDefaultsOnlyWhenTheKeychainFails() {
        let memory = SecretStore.Memory(failWrites: true)
        let store = SecretStore.inMemory(memory)
        AppDefaults.setFTPPassword("first23456", defaults: defaults, store: store)
        XCTAssertEqual(defaults.string(forKey: SettingsKey.ftpPassword), "first23456")
        XCTAssertEqual(AppDefaults.ftpPasswordValue(defaults, store: store), "first23456")
        memory.failWrites = false
        AppDefaults.setFTPPassword("second2345", defaults: defaults, store: store)
        XCTAssertNil(defaults.object(forKey: SettingsKey.ftpPassword))
        XCTAssertEqual(AppDefaults.ftpPasswordValue(defaults, store: store), "second2345")
    }

    // MARK: Keychain

    /// The real Keychain: generic password, this device only, after first unlock, not synchronised.
    /// Unsigned simulator test builds have no Keychain access; the test is skipped there.
    func testKeychainRoundTripAndAttributes() throws {
        let service = "CameraTransferTests.secrets.\(UUID().uuidString)"
        let store = SecretStore.keychain(service: service)
        defer { store.remove("k") }
        guard store.set("v1", for: "k") else {
            throw XCTSkip("No Keychain access in this test build")
        }
        XCTAssertEqual(store.read("k"), .found("v1"))
        XCTAssertTrue(store.set("v2", for: "k"), "update in place")
        XCTAssertEqual(store.read("k"), .found("v2"))
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "k",
                                      kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitOne]
        var result: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
        let attributes = try XCTUnwrap(result as? [String: Any])
        XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertNotEqual(attributes[kSecAttrSynchronizable as String] as? Bool, true)
        XCTAssertTrue(store.remove("k"))
        XCTAssertEqual(store.read("k"), .missing)
    }

    // MARK: Pasteboard and log

    func testCopyingAQRCodeIsLocalOnlyAndExpires() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let options = SecretPasteboard.options(now: now)
        XCTAssertEqual(options[.localOnly] as? Bool, true, "no Universal Clipboard")
        let expiry = try XCTUnwrap(options[.expirationDate] as? Date)
        XCTAssertEqual(expiry.timeIntervalSince(now), 120, accuracy: 0.001)
        let pasteboard = try XCTUnwrap(UIPasteboard(name: UIPasteboard.Name("secret-test-\(UUID().uuidString)"), create: true))
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        SecretPasteboard.copy("WIFI:S:CAM-TEST;P:12345678;;", to: pasteboard)
        XCTAssertEqual(pasteboard.string, "WIFI:S:CAM-TEST;P:12345678;;")
    }

    func testTheQRLogLineNeverHoldsThePassword() {
        let wifi = CameraQRCode.logSummary("WIFI:T:WPA;S:CAM-TEST;P:12345678;;")
        XCTAssertFalse(wifi.contains("12345678"), wifi)
        XCTAssertTrue(wifi.contains("CAM-TEST"), wifi)
        XCTAssertTrue(wifi.contains("8 characters"), wifi)
        // OIS3 with a Bluetooth passcode (obfuscated fields; the substitution is its own inverse).
        let encode = CameraQRCode.oisSubstitute
        let ois = "OIS3,1,1,\(encode("OM-5-P-123456")),\(encode("PASS9876")),\(encode("OM-5-BT")),\(encode("424242"))"
        let line = CameraQRCode.logSummary(ois)
        for secret in ["PASS9876", "424242", encode("PASS9876"), encode("424242"), ois] {
            XCTAssertFalse(line.contains(secret), "\(secret) in \(line)")
        }
        XCTAssertTrue(line.contains("Bluetooth passcode hidden"), line)
        let unknown = CameraQRCode.logSummary("PAIR:secret-token-abc")
        XCTAssertFalse(unknown.contains("secret-token"), unknown)
    }
}
