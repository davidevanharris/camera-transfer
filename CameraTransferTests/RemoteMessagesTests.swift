import XCTest
@testable import CameraTransfer

final class RemoteMessagesTests: XCTestCase {
    func testSteppingMovesThroughOptionsAndStopsAtEnds() {
        let setting = RemoteSetting(kind: .aperture, value: "F4", options: ["F2.8", "F4", "F5.6"])
        XCTAssertEqual(setting.stepped(by: 1), "F5.6")
        XCTAssertEqual(setting.stepped(by: -1), "F2.8")
        XCTAssertNil(setting.stepped(by: 2))
        XCTAssertNil(setting.stepped(by: -2))
    }

    func testSteppingWithUnknownCurrentValueDoesNothing() {
        let setting = RemoteSetting(kind: .iso, value: "AUTO", options: ["100", "200"])
        XCTAssertNil(setting.stepped(by: 1))
    }

    func testCommandsRoundTripThroughTheWireFormat() {
        let commands: [RemoteCommand] = [
            .selectCamera(.olympus), .connect, .disconnect, .takePicture, .halfPress(true),
            .toggleRecording, .setSetting(.shutterSpeed, "1/250"), .stepSetting(.iso, -1),
            .refreshSettings, .requestSnapshot, .setWatchPreview(false)
        ]
        for command in commands {
            let message = RemoteWire.message(for: command)
            XCTAssertEqual(RemoteWire.command(from: message), command)
        }
    }

    func testSnapshotRoundTrips() throws {
        let snapshot = RemoteSnapshot(camera: .ricoh,
                                      connection: .connected,
                                      statusText: "Connected",
                                      capabilities: [.shutter, .liveView],
                                      isRecording: false,
                                      isBusy: true,
                                      settings: [RemoteSetting(kind: .exposureCompensation, value: "+0.3", options: ["0.0", "+0.3"])],
                                      batteryPercent: 80,
                                      shotCount: 3)
        let data = try XCTUnwrap(RemoteWire.encode(snapshot))
        XCTAssertEqual(RemoteWire.snapshot(from: [RemoteWire.snapshotKey: data]), snapshot)
    }

    func testCameraIDsMatchCameraModels() {
        for camera in RemoteCameraID.allCases {
            XCTAssertEqual(camera.cameraModel.rawValue, camera.rawValue)
        }
    }
}
