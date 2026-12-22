import XCTest
@testable import CameraTransfer

/// Round three, item C: the first run says only what is true, explains the Camera prompt card reading
/// triggers, and a refusal is not a dead end.
final class ImportFirstRunTests: XCTestCase {
    func testByItselfOnlyOnceBrowsingIsOn() {
        XCTAssertTrue(ImportFirstRunWording.connectedFooter(browsing: true).contains("by itself"))
        XCTAssertTrue(ImportFirstRunWording.connectedFooter(browsing: false).hasPrefix("Tap Find Cards and Cameras on a Cable first"))
        XCTAssertFalse(ImportFirstRunWording.emptyMessage(browsing: false).contains("by itself"))
        XCTAssertTrue(ImportFirstRunWording.findFooter.contains("Camera access"), "the prompt is primed")
    }

    func testFootnoteNamesTheRealButton() {
        XCTAssertTrue(ImportFirstRunWording.nothingShowsUp.contains("Browse Files"))
        XCTAssertFalse(ImportFirstRunWording.nothingShowsUp.contains("Choose a folder"))
    }

    func testRefusedCameraAccessTurnsCardReadingOff() {
        XCTAssertTrue(DeviceBrowserService.isOff("Not allowed"))
        XCTAssertTrue(DeviceBrowserService.isOff("Restricted"))
        XCTAssertFalse(DeviceBrowserService.isOff("Allowed"))
        XCTAssertFalse(DeviceBrowserService.isOff(""))
        XCTAssertTrue(ImportFirstRunWording.cardReadingOff.hasPrefix("Card reading is off. Allow it in Settings"))
    }

    func testPurposeStringsArePlainAndShort() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/Info.plist")
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        for key in ["NSLocalNetworkUsageDescription", "NSBluetoothAlwaysUsageDescription", "NSCameraUsageDescription",
                    "NSPhotoLibraryUsageDescription"] {
            let text = try XCTUnwrap(plist[key] as? String, key)
            XCTAssertLessThanOrEqual(text.split(separator: " ").count, 30, key)
            for jargon in ["UDP", "TCP", "FTP", "recognise"] { XCTAssertFalse(text.contains(jargon), "\(key): \(jargon)") }
        }
        let camera = try XCTUnwrap(plist["NSCameraUsageDescription"] as? String)
        XCTAssertTrue(camera.hasPrefix("To read a memory card or camera you plug in"), "the common reason comes first")
    }
}
