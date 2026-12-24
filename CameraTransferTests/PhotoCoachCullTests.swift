import XCTest
@testable import CameraTransfer

// Photo Coach in Cull's viewers: the settings line under the photo's name, and the settings Cull stored for a
// Photos item (no file to read). All data is synthetic.
@MainActor
final class PhotoCoachCullTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_700_000_000)

    func testSettingsLineListsWhatIsKnown() {
        var shot = LearnShot(camera: LearnCamera(key: "TEST|BODY", name: "Test body", family: .other))
        shot.exposureTime = 1.0 / 500
        shot.fNumber = 5.6
        shot.iso = 800
        shot.focalLength = 300
        XCTAssertEqual(PhotoCoachCullSheet.settingsLine(shot), "Test body · 1/500 s · f/5.6 · ISO 800 · 300 mm")
        shot.exposureTime = 2
        XCTAssertEqual(PhotoCoachCullSheet.settingsLine(shot), "Test body · 2.0 s · f/5.6 · ISO 800 · 300 mm")
    }

    func testSettingsLineLeavesOutZerosAndTheUnknownCamera() {
        var shot = LearnShot(camera: .unknown)
        shot.exposureTime = 0
        shot.fNumber = 0
        shot.iso = 0
        shot.focalLength = 0
        XCTAssertNil(PhotoCoachCullSheet.settingsLine(shot), "nothing worth showing")
        shot.iso = 200
        XCTAssertEqual(PhotoCoachCullSheet.settingsLine(shot), "ISO 200")
        XCTAssertNil(PhotoCoachCullSheet.settingsLine(nil))
    }

    func testPhotosItemUsesTheSettingsCullStored() throws {
        let item = CullItem(id: .photosAsset("ASSET-1"), name: "P1", assetIdentifier: "ASSET-1", captureDate: date,
                            shot: CullShotInfo(exposureTime: 1.0 / 250, fNumber: 6.3, iso: 1600, focalLength: 400),
                            cameraName: "Test body", photosExtensions: ["JPG", "ARW"])
        let shot = try XCTUnwrap(PhotoCoachCullSheet.readShot(item))
        XCTAssertEqual(shot.camera.name, "Test body")
        XCTAssertEqual(shot.exposureTime ?? 0, 1.0 / 250, accuracy: 1e-9)
        XCTAssertEqual(shot.fNumber, 6.3)
        XCTAssertEqual(shot.iso, 1600)
        XCTAssertEqual(shot.focalLength, 400)
        XCTAssertTrue(shot.format.hasRAW)
    }

    func testPhotosItemWithoutStoredSettingsHasNoShot() {
        let bare = CullItem(id: .photosAsset("ASSET-2"), name: "P2", assetIdentifier: "ASSET-2", captureDate: date)
        XCTAssertNil(PhotoCoachCullSheet.readShot(bare))
        let empty = CullItem(id: .photosAsset("ASSET-3"), name: "P3", assetIdentifier: "ASSET-3", captureDate: date,
                             shot: CullShotInfo(), cameraName: "Test body")
        XCTAssertNil(PhotoCoachCullSheet.readShot(empty), "a camera name alone says nothing about settings")
        XCTAssertNil(PhotoCoachCullSheet.readShot(nil))
    }

    func testNoCameraNameStillKeepsTheSettings() throws {
        let item = CullItem(id: .photosAsset("ASSET-4"), name: "P4", assetIdentifier: "ASSET-4", captureDate: date,
                            shot: CullShotInfo(exposureTime: 1.0 / 60))
        let shot = try XCTUnwrap(PhotoCoachCullSheet.readShot(item))
        XCTAssertEqual(shot.camera, .unknown)
        XCTAssertEqual(PhotoCoachCullSheet.settingsLine(shot), "1/60 s")
    }
}
