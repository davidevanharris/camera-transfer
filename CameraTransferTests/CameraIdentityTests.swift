import XCTest
@testable import CameraTransfer

final class CameraIdentityTests: XCTestCase {

    func testStoredIdentitiesOfExistingCamerasAreUnchanged() {
        // Raw values and folder names are on disk (indexes, baselines, link store, Documents folders).
        XCTAssertEqual(CameraModel.olympus.rawValue, "olympus")
        XCTAssertEqual(CameraModel.ricoh.rawValue, "ricoh")
        XCTAssertEqual(CameraModel.sony.rawValue, "sony")
        XCTAssertEqual(CameraModel.olympus.folderName, "OM System OM-3")
        XCTAssertEqual(CameraModel.ricoh.folderName, "Ricoh GR IV")
        XCTAssertEqual(CameraModel.sony.folderName, "Sony A7CR")
        XCTAssertEqual(SettingsKey.olympusBaseURL, "olympusBaseURL")
    }

    func testNewCamerasHaveTheirOwnIdentity() {
        XCTAssertEqual(CameraModel.om5.shortName, "OM-5")
        XCTAssertEqual(CameraModel.om5.folderName, "OM System OM-5")
        XCTAssertEqual(CameraModel.djiAction6.displayName, "DJI Osmo Action 6")
        XCTAssertEqual(Set(CameraModel.allCases.map(\.folderName)).count, CameraModel.allCases.count)
        XCTAssertEqual(Set(CameraModel.allCases.map(\.rawValue)).count, CameraModel.allCases.count)
    }

    func testOrderAndRoutes() {
        XCTAssertEqual(CameraModel.displayOrder, [.olympus, .om5, .ricoh, .djiAction6, .sony])
        XCTAssertEqual(Set(CameraModel.displayOrder), Set(CameraModel.allCases))
        XCTAssertEqual(CameraModel.wifiCameras, [.olympus, .om5, .ricoh, .djiAction6])
        XCTAssertEqual(CameraModel.om5.route, .olympusWiFi)
        XCTAssertEqual(CameraModel.djiAction6.route, .djiWiFi)
        XCTAssertEqual(CameraModel.sony.route, .ftpPush)
    }

    func testBaseURLsAreIndependent() {
        let defaults = UserDefaults(suiteName: "CameraIdentityTests-\(UUID().uuidString)")!
        AppDefaults.registerAndPrepare(defaults)
        XCTAssertEqual(AppDefaults.baseURL(for: .om5, defaults: defaults)?.absoluteString, "http://192.168.0.10")
        defaults.set("http://10.0.0.5", forKey: SettingsKey.olympusBaseURL)
        XCTAssertEqual(AppDefaults.baseURL(for: .olympus, defaults: defaults)?.absoluteString, "http://10.0.0.5")
        XCTAssertEqual(AppDefaults.baseURL(for: .om5, defaults: defaults)?.absoluteString, "http://192.168.0.10")
        XCTAssertEqual(AppDefaults.baseURL(for: .djiAction6, defaults: defaults)?.absoluteString, "http://192.168.2.1")
        XCTAssertNil(AppDefaults.baseURL(for: .sony, defaults: defaults))
        XCTAssertEqual(AppDefaults.baseURLKey(for: .om5), SettingsKey.om5BaseURL)
    }

    func testExistingLinkStoreEntriesStillDecodeAsOM3() {
        let json = #"[{"localIdentifier": "A", "originalFilename": "P1.JPG", "camera": "olympus"}, {"localIdentifier": "B", "originalFilename": "P2.JPG", "camera": "om5"}]"#
        let links = PhotoLinkStore.decode(Data(json.utf8))
        XCTAssertEqual(links?.map(\.camera), [.olympus, .om5])
    }

    func testExistingOM3FolderIsStillInferred() {
        XCTAssertEqual(CameraModel.inferred(from: URL(fileURLWithPath: "/d/Documents/OM System OM-3/100OMSYS/P1.JPG")), .olympus)
        XCTAssertEqual(CameraModel.inferred(from: URL(fileURLWithPath: "/d/Documents/OM System OM-5/100OMSYS/P1.JPG")), .om5)
    }

    func testDownloadIndexesAreSeparate() {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let store = LibraryStore(documentsURL: temp, indexDirectory: temp.appendingPathComponent("idx"))
        store.markDownloaded("/DCIM/100OMSYS/P1.JPG", camera: .olympus)
        XCTAssertTrue(store.downloadedIDs(for: .om5).isEmpty)
        store.setBaseline(["x"], for: .olympus)
        XCTAssertNil(store.baselineIDs(for: .om5))
        // The OM-3 index keeps its old file name.
        XCTAssertTrue(FileManager.default.fileExists(atPath: temp.appendingPathComponent("idx/olympus.json").path))
    }

    func testModelRecognition() {
        XCTAssertEqual(CameraIdentity.recognized(reportedModel: "OM-5"), .om5)
        XCTAssertEqual(CameraIdentity.recognized(reportedModel: "OM SYSTEM OM-3"), .olympus)
        XCTAssertEqual(CameraIdentity.recognized(reportedModel: "om 5"), .om5)
        XCTAssertNil(CameraIdentity.recognized(reportedModel: "E-M5MarkIII"))
        XCTAssertNil(CameraIdentity.recognized(reportedModel: "OM System camera"))
    }

    func testAcceptance() {
        XCTAssertTrue(CameraIdentity.accepts(.om5, reportedModel: "OM-5", lastConnected: .olympus))
        XCTAssertFalse(CameraIdentity.accepts(.olympus, reportedModel: "OM-5", lastConnected: .olympus))
        XCTAssertFalse(CameraIdentity.accepts(.om5, reportedModel: "OM-3", lastConnected: .om5))
        // Unrecognised: only the camera connected by hand last (OM-3 by default, as before).
        XCTAssertTrue(CameraIdentity.accepts(.olympus, reportedModel: "OM System camera", lastConnected: nil))
        XCTAssertFalse(CameraIdentity.accepts(.om5, reportedModel: "OM System camera", lastConnected: nil))
        XCTAssertTrue(CameraIdentity.accepts(.om5, reportedModel: "OM System camera", lastConnected: .om5))
        // Other cameras are not affected.
        XCTAssertTrue(CameraIdentity.accepts(.ricoh, reportedModel: "OM-5", lastConnected: .olympus))
    }

    func testOM5InstructionsSayUnverified() {
        XCTAssertEqual(ConnectionInstructionsView.steps(for: .om5).count, ConnectionInstructionsView.steps(for: .olympus).count)
        XCTAssertTrue(ConnectionInstructionsView.steps(for: .om5).joined().contains("OM System OM-5"))
    }
}
