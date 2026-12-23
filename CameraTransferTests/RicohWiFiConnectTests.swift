import XCTest
import NetworkExtension
@testable import CameraTransfer

/// The Ricoh Bluetooth → Wi-Fi steps with a fake camera and a fake iOS (synthetic names only).
@MainActor
final class RicohWiFiConnectTests: XCTestCase {

    private final class FakeCamera {
        var wakeError: Error?
        var ssid = "GR_000000"
        var passphrase: String? = "synthetic-pass"
        var joinAnswers: [HotspotJoinResult] = []
        var reachError: Error?
        var calls: [String] = []
        var sleeps: [TimeInterval] = []
        var stages: [String] = []
    }

    private func steps(_ fake: FakeCamera) -> RicohWiFiConnect {
        RicohWiFiConnect(
            wake: {
                fake.calls.append("wake")
                if let error = fake.wakeError { throw error }
                return (ssid: fake.ssid, passphrase: fake.passphrase)
            },
            join: { ssid, passphrase in
                fake.calls.append("join \(ssid) \(passphrase)")
                return fake.joinAnswers.isEmpty ? .joined : fake.joinAnswers.removeFirst()
            },
            reach: {
                fake.calls.append("reach")
                if let error = fake.reachError { throw error }
            },
            sleep: { fake.sleeps.append($0) },
            progress: { fake.stages.append($0) },
            log: { _ in })
    }

    func testWakeJoinThenReachInThatOrder() async throws {
        let fake = FakeCamera()
        try await steps(fake).run()
        XCTAssertEqual(fake.calls, ["wake", "join GR_000000 synthetic-pass", "reach"])
        XCTAssertEqual(fake.sleeps, [3], "waits for the access point before the first join")
        XCTAssertEqual(fake.stages.first, "Turning on the camera's Wi-Fi over Bluetooth…")
        XCTAssertEqual(fake.stages.last, "Waiting for the camera to answer…")
    }

    func testJoinIsRetriedWhileTheAccessPointComesUp() async throws {
        let fake = FakeCamera()
        fake.joinAnswers = [.failed(HotspotJoiner.notJoinedReason), .failed(HotspotJoiner.notJoinedReason), .joined]
        try await steps(fake).run()
        XCTAssertEqual(fake.calls.filter { $0.hasPrefix("join") }.count, 3)
        XCTAssertEqual(fake.calls.last, "reach")
        XCTAssertEqual(fake.sleeps, RicohWiFiConnect.joinDelays)
        XCTAssertTrue(fake.stages.contains { $0.contains("try 3 of 3") })
    }

    func testJoinThatNeverWorksSaysWhichStepFailedAndNeverTriesTheCamera() async {
        let fake = FakeCamera()
        fake.joinAnswers = Array(repeating: .failed(HotspotJoiner.notJoinedReason), count: 3)
        do {
            try await steps(fake).run()
            XCTFail("expected an error")
        } catch RicohConnectError.manualJoinRequired(let ssid, let passphrase, let reason) {
            XCTAssertEqual(ssid, "GR_000000")
            XCTAssertEqual(passphrase, "synthetic-pass")
            XCTAssertTrue(reason.contains(HotspotJoiner.notJoinedReason))
            XCTAssertTrue(reason.contains("Action Mode"), "says what to do on the camera")
            XCTAssertTrue(reason.contains("VPN"), "says what to try on this device")
            XCTAssertTrue(reason.contains("no other phone or tablet"))
            let message = RicohConnectError.manualJoinRequired(ssid: ssid, passphrase: passphrase, reason: reason).errorDescription ?? ""
            XCTAssertTrue(message.hasPrefix("Couldn\u{2019}t join the camera\u{2019}s Wi-Fi"), message)
            XCTAssertFalse(message.contains("Can\u{2019}t reach"))
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertFalse(fake.calls.contains("reach"), "no request to the camera before a join")
    }

    func testCancelledOrRejectedJoinIsNotRetried() async {
        for reason in [HotspotJoiner.cancelledReason, HotspotJoiner.rejectedPasswordReason] {
            let fake = FakeCamera()
            fake.joinAnswers = [.failed(reason)]
            do { try await steps(fake).run(); XCTFail("expected an error") } catch {}
            XCTAssertEqual(fake.calls.filter { $0.hasPrefix("join") }.count, 1, reason)
        }
    }

    func testUnreadablePasswordGoesStraightToManualJoin() async {
        let fake = FakeCamera()
        fake.passphrase = nil
        do {
            try await steps(fake).run()
            XCTFail("expected an error")
        } catch RicohConnectError.manualJoinRequired(_, let passphrase, let reason) {
            XCTAssertNil(passphrase)
            XCTAssertEqual(reason, RicohWiFiConnect.passwordUnreadableReason)
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertEqual(fake.calls, ["wake"])
    }

    func testCameraThatDoesNotTurnOnItsWiFiStopsBeforeJoining() async {
        let fake = FakeCamera()
        fake.wakeError = RicohBLEError.wifiNotStarted
        do {
            try await steps(fake).run()
            XCTFail("expected an error")
        } catch {
            let message = CameraError.userMessage(for: error, baseURL: URL(string: "http://192.168.0.1"))
            XCTAssertTrue(message.hasPrefix("The camera did not turn on its Wi-Fi."), message)
            XCTAssertTrue(message.contains("Action Mode"))
        }
        XCTAssertEqual(fake.calls, ["wake"])
    }

    func testCameraSilentAfterAJoinKeepsTheNetworkError() async {
        let fake = FakeCamera()
        fake.reachError = URLError(.timedOut)
        do {
            try await steps(fake).run()
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
        }
    }

    // MARK: HotspotJoiner

    func testJoinerTrustsIOSOnlyWhenNoCheckIsGiven() async {
        let result = await HotspotJoiner.join(apply: { .some(nil) }, isOnNetwork: nil, sleep: { _ in })
        XCTAssertEqual(result, .joined)
    }

    func testJoinerNoAnswerFromIOS() async {
        let result = await HotspotJoiner.join(apply: { nil }, isOnNetwork: { true }, sleep: { _ in })
        XCTAssertEqual(result, .failed(HotspotJoiner.noAnswerReason))
    }

    func testJoinerSuccessWithoutAnAddressOnTheCameraNetworkIsAFailure() async {
        var sleeps = 0
        let result = await HotspotJoiner.join(apply: { .some(nil) }, isOnNetwork: { false },
                                              sleep: { _ in sleeps += 1 }, verifyTimeout: 5)
        XCTAssertEqual(result, .failed(HotspotJoiner.notJoinedReason))
        XCTAssertEqual(sleeps, 5)
    }

    func testJoinerWaitsForTheAddress() async {
        var checks = 0
        let result = await HotspotJoiner.join(apply: { .some(nil) }, isOnNetwork: { checks += 1; return checks >= 3 },
                                              sleep: { _ in })
        XCTAssertEqual(result, .joined)
        XCTAssertEqual(checks, 3)
    }

    func testJoinerAlreadyAssociatedIsCheckedToo() async {
        let already = NSError(domain: NEHotspotConfigurationErrorDomain, code: NEHotspotConfigurationError.alreadyAssociated.rawValue)
        let result = await HotspotJoiner.join(apply: { .some(already) }, isOnNetwork: { false }, sleep: { _ in }, verifyTimeout: 1)
        XCTAssertEqual(result, .failed(HotspotJoiner.notJoinedReason))
    }

    func testJoinerErrors() {
        let denied = NSError(domain: NEHotspotConfigurationErrorDomain, code: NEHotspotConfigurationError.userDenied.rawValue)
        let password = NSError(domain: NEHotspotConfigurationErrorDomain, code: NEHotspotConfigurationError.invalidWPAPassphrase.rawValue)
        XCTAssertEqual(HotspotJoiner.interpret(denied), .failed(HotspotJoiner.cancelledReason))
        XCTAssertEqual(HotspotJoiner.interpret(password), .failed(HotspotJoiner.rejectedPasswordReason))
        XCTAssertEqual(HotspotJoiner.interpret(nil), .joined)
    }

    // MARK: Network check

    func testWiFiAddressOnTheCameraNetwork() {
        let host = "192.168.0.1"
        XCTAssertTrue(NetworkInterfaces.hasWiFiAddress(onNetworkOf: host, in: [LocalAddress(interface: "en0", address: "192.168.0.23")]))
        XCTAssertFalse(NetworkInterfaces.hasWiFiAddress(onNetworkOf: host, in: [LocalAddress(interface: "en0", address: "10.0.0.5")]))
        XCTAssertFalse(NetworkInterfaces.hasWiFiAddress(onNetworkOf: host, in: [LocalAddress(interface: "bridge100", address: "192.168.0.23")]),
                       "Personal Hotspot is not the camera's network")
        XCTAssertFalse(NetworkInterfaces.hasWiFiAddress(onNetworkOf: host, in: []))
        XCTAssertFalse(NetworkInterfaces.hasWiFiAddress(onNetworkOf: "localhost", in: [LocalAddress(interface: "en0", address: "192.168.0.23")]))
        XCTAssertTrue(NetworkInterfaces.isIPv4("192.168.0.1"))
        XCTAssertFalse(NetworkInterfaces.isIPv4("localhost"))
    }

    // MARK: Bluetooth value

    func testNetworkTypeValue() {
        XCTAssertEqual(RicohBLEDecoding.accessPointIsOn(Data([0x01])), true)
        XCTAssertEqual(RicohBLEDecoding.accessPointIsOn(Data([0x00])), false)
        XCTAssertNil(RicohBLEDecoding.accessPointIsOn(Data()))
        XCTAssertNil(RicohBLEDecoding.accessPointIsOn(Data([0x05])))
    }

    // MARK: Details sheet

    func testDetailsSheetOnlyWhenConnected() {
        XCTAssertFalse(CameraDestination.offersDetails(nil))
        let model = CameraBrowserViewModel(camera: .olympus)
        model.connection = .failed("synthetic")
        XCTAssertFalse(CameraDestination.offersDetails(model), "the page already shows the error")
        model.connection = .connected("Synthetic camera")
        XCTAssertTrue(CameraDestination.offersDetails(model))
    }
}
