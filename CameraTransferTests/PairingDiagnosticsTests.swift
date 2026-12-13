import XCTest
import CoreBluetooth
@testable import CameraTransfer

final class PairingDiagnosticsTests: XCTestCase {

    // MARK: GR IV Bluetooth helpers

    func testServiceRoles() {
        XCTAssertEqual(RicohBLEDecoding.serviceRole("9a5ed1c5-74cc-4c50-b5b6-66a48e7ccff1"), "Camera Information")
        XCTAssertEqual(RicohBLEDecoding.serviceRole("0F291746-0C80-4726-87A7-3C501FD3B4B6"), "Bluetooth control")
        XCTAssertEqual(RicohBLEDecoding.serviceRole("F37F568F-9071-445D-A938-5441F2E82399"), "WLAN control")
        XCTAssertEqual(RicohBLEDecoding.serviceRole("180A"), "Device Information")
        XCTAssertNil(RicohBLEDecoding.serviceRole("1234"))
        XCTAssertEqual(RicohBLEUUID.serialNumber.uuidString, "0D2FC4D5-5CB3-4CDE-B519-445E599957D8")
        XCTAssertEqual(RicohBLEUUID.clientName.uuidString, "FE3A32F8-A189-42DE-A391-BC81AE4DAA76")
    }

    func testPropertiesDescription() {
        XCTAssertEqual(RicohBLEDecoding.describe([.read, .notify]), "read,notify")
        XCTAssertEqual(RicohBLEDecoding.describe([.write, .writeWithoutResponse, .indicate]), "write,writeWithoutResponse,indicate")
        XCTAssertEqual(RicohBLEDecoding.describe([]), "none")
    }

    func testClientNameIsPrintableAndAtMost32Bytes() {
        XCTAssertEqual(String(decoding: RicohBLEDecoding.clientName(from: "Test iPhone"), as: UTF8.self), "Test iPhone")
        let long = RicohBLEDecoding.clientName(from: String(repeating: "é", count: 40))
        XCTAssertLessThanOrEqual(long.count, 32)
        XCTAssertEqual(long.count, 32, "16 two-byte characters, never cut in the middle of one")
        XCTAssertEqual(String(decoding: RicohBLEDecoding.clientName(from: "A\u{0001}B\n"), as: UTF8.self), "AB")
        XCTAssertEqual(String(decoding: RicohBLEDecoding.clientName(from: "  "), as: UTF8.self), "iPhone")
    }

    func testErrorSummaryHasDomainAndCode() {
        let error = NSError(domain: CBATTErrorDomain, code: CBATTError.Code.insufficientEncryption.rawValue,
                            userInfo: [NSLocalizedDescriptionKey: "Encryption is insufficient."])
        XCTAssertEqual(RicohBLEDecoding.errorSummary(error), "Encryption is insufficient. [CBATTErrorDomain 15]")
        XCTAssertTrue(RicohBLEError.isPairingError(error))
        let removed = NSError(domain: CBErrorDomain, code: CBError.Code.peerRemovedPairingInformation.rawValue)
        XCTAssertTrue(RicohBLEError.isPairingError(removed))
        XCTAssertFalse(RicohBLEError.isPairingError(NSError(domain: NSURLErrorDomain, code: -1001)))
    }

    func testOperationModeOnlyByKnownPrefix() {
        let found = RicohBLEDecoding.uuid(withPrefix: "1452335A", in: ["2A19", "1452335a-0000-1111-2222-333344445555"])
        XCTAssertEqual(found, "1452335a-0000-1111-2222-333344445555")
        XCTAssertNil(RicohBLEDecoding.uuid(withPrefix: "1452335A", in: ["9111CDD0-9F01-45C4-A2D4-E09E8FB0424D"]))
    }

    func testAdvertisementDescription() {
        let text = RicohBLEDecoding.describeAdvertisement([
            CBAdvertisementDataLocalNameKey: "GR_A1B2C3",
            CBAdvertisementDataManufacturerDataKey: Data([0x5F, 0x00, 0x01]),
            CBAdvertisementDataServiceUUIDsKey: [CBUUID(string: "180A")]
        ])
        XCTAssertTrue(text.contains("name \"GR_A1B2C3\""))
        XCTAssertTrue(text.contains("manufacturer 5F 00 01"))
        XCTAssertTrue(text.contains("services 180A"))
        XCTAssertEqual(RicohBLEDecoding.describeAdvertisement([:]), "(no advertisement data)")
    }

    func testReconnectBackoffAndCooldown() {
        let delays = RicohBLETiming.reconnectDelays()
        XCTAssertEqual(delays.first, 3)
        XCTAssertEqual(delays.max(), 15)
        XCTAssertLessThanOrEqual(delays.reduce(0, +), 120)
        XCTAssertGreaterThan(delays.reduce(0, +), 100)
        XCTAssertEqual(delays, delays.sorted())
        let now = Date()
        XCTAssertEqual(RicohBLETiming.cooldownRemaining(lastAttempt: nil, now: now), 0)
        XCTAssertEqual(RicohBLETiming.cooldownRemaining(lastAttempt: now.addingTimeInterval(-5), now: now), 10, accuracy: 0.001)
        XCTAssertEqual(RicohBLETiming.cooldownRemaining(lastAttempt: now.addingTimeInterval(-20), now: now), 0)
    }

    func testInstructionsNoLongerPromiseACodeAtTheWrongTime() {
        let text = RicohPairingView.steps.joined(separator: " ")
        XCTAssertTrue(text.contains("Start pairing"))
        XCTAssertTrue(text.contains("6-digit code"))
        XCTAssertTrue(text.contains("Execute Pairing"))
    }

    // MARK: Camera QR codes

    func testOISSubstitutionIsItsOwnInverse() {
        for sample in ["OMCAMERA", "PASSWORD1", "E-M1-12345", "$%*+-/.:", "abc lower"] {
            XCTAssertEqual(CameraQRCode.oisSubstitute(CameraQRCode.oisSubstitute(sample)), sample)
        }
        XCTAssertEqual(CameraQRCode.oisAlphabet.count, 44)
        // Index 0 ("0") maps to index 41 ("/").
        XCTAssertEqual(CameraQRCode.oisSubstitute("0"), "/")
        XCTAssertEqual(CameraQRCode.oisSubstitute("lower"), "lower", "characters outside the alphabet are unchanged")
    }

    func testOIS1AndOIS3() {
        let encode = CameraQRCode.oisSubstitute
        let ois1 = CameraQRCode.parse("OIS1,\(encode("OLYMPUSTG6")),\(encode("PASSWORD1"))")
        XCTAssertEqual(ois1, CameraQRCredentials(ssid: "OLYMPUSTG6", password: "PASSWORD1", format: "OIS1"))
        let ois3 = CameraQRCode.parse("OIS3,V1,V2,\(encode("OM-5-P-123456")),\(encode("12345678")),\(encode("OM5BT")),\(encode("0000"))")
        XCTAssertEqual(ois3?.ssid, "OM-5-P-123456")
        XCTAssertEqual(ois3?.password, "12345678")
        XCTAssertEqual(ois3?.bluetoothName, "OM5BT")
        XCTAssertEqual(ois3?.format, "OIS3")
        XCTAssertNil(CameraQRCode.parse("OIS3,v1,v2,ssid,pw"))
        XCTAssertNil(CameraQRCode.parse("OIS1,onlyssid"))
        XCTAssertNil(CameraQRCode.parse("https://example.com/grworld"))
    }

    func testStandardWiFiCode() {
        XCTAssertEqual(CameraQRCode.parse("WIFI:T:WPA;S:MyCam;P:se\\;cret;;"),
                       CameraQRCredentials(ssid: "MyCam", password: "se;cret", format: "WIFI"))
        XCTAssertNil(CameraQRCode.parse("WIFI:T:WPA;S:;P:pw;;"))
        XCTAssertEqual(CameraQRCode.hex("OI"), "4F 49")
    }
}
