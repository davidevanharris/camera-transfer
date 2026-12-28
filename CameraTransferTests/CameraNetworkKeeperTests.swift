import XCTest
@testable import CameraTransfer

/// When the camera's Wi-Fi is kept and when it is forgotten (fake hotspot manager, synthetic names).
@MainActor
final class CameraNetworkKeeperTests: XCTestCase {

    private final class FakeHotspots: HotspotConfigurationRemoving {
        var removed: [String] = []
        func removeConfiguration(forSSID ssid: String) { removed.append(ssid) }
    }

    private var defaults: UserDefaults!
    private var suiteName = ""

    override func setUp() {
        super.setUp()
        suiteName = "CameraNetworkKeeperTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    /// Kept joined only where a continued task can go on downloading in the background; otherwise
    /// join-once (iOS removes it when the app ends, so it never rejoins the camera by itself).
    func testJoinIsPersistentOnlyWhereDownloadsCanGoOnInTheBackground() {
        XCTAssertTrue(HotspotJoiner.joinsToLast(continuedTaskAvailable: true))
        XCTAssertFalse(HotspotJoiner.joinsToLast(continuedTaskAvailable: false))
        XCTAssertEqual(HotspotJoiner.keepsNetworkInBackground, BackgroundWork.defaultScheduler() != nil)
    }

    func testPolicy() {
        for event in [CameraNetworkEvent.joinFailed, .connectFailed, .disconnected, .sessionEnded] {
            XCTAssertFalse(CameraNetworkPolicy.shouldForget(event, transferRunning: true, stillConnected: false),
                           "never while a transfer runs (\(event))")
        }
        XCTAssertTrue(CameraNetworkPolicy.shouldForget(.joinFailed, transferRunning: false, stillConnected: false))
        XCTAssertTrue(CameraNetworkPolicy.shouldForget(.connectFailed, transferRunning: false, stillConnected: false))
        XCTAssertTrue(CameraNetworkPolicy.shouldForget(.disconnected, transferRunning: false, stillConnected: true))
        XCTAssertTrue(CameraNetworkPolicy.shouldForget(.sessionEnded, transferRunning: false, stillConnected: false))
        XCTAssertFalse(CameraNetworkPolicy.shouldForget(.sessionEnded, transferRunning: false, stillConnected: true),
                       "the user is still browsing the camera")
    }

    func testStaleConfigurationIsRemovedBeforeEveryJoin() {
        let fake = FakeHotspots()
        let keeper = CameraNetworkKeeper(manager: fake, defaults: defaults)
        keeper.prepareJoin(ssid: "GR_000000")
        XCTAssertEqual(fake.removed, ["GR_000000"])
    }

    func testJoinedNetworkIsKeptThenForgottenOnDisconnect() {
        let fake = FakeHotspots()
        let keeper = CameraNetworkKeeper(manager: fake, defaults: defaults)
        keeper.joinFinished(ssid: "GR_000000", camera: .ricoh, result: .joined, transferRunning: false)
        XCTAssertEqual(keeper.joined[.ricoh], "GR_000000")
        XCTAssertTrue(fake.removed.isEmpty, "kept while in use")
        XCTAssertNil(keeper.release(camera: .ricoh, event: .disconnected, transferRunning: true), "Auto-Transfer still running")
        XCTAssertTrue(fake.removed.isEmpty)
        XCTAssertEqual(keeper.release(camera: .ricoh, event: .disconnected, transferRunning: false), "GR_000000")
        XCTAssertEqual(fake.removed, ["GR_000000"])
        XCTAssertNil(keeper.joined[.ricoh])
        XCTAssertNil(keeper.release(camera: .ricoh, event: .disconnected, transferRunning: false), "only once")
        XCTAssertEqual(fake.removed.count, 1)
    }

    func testFailedJoinIsForgotten() {
        let fake = FakeHotspots()
        let keeper = CameraNetworkKeeper(manager: fake, defaults: defaults)
        keeper.joinFinished(ssid: "GR_000000", camera: .ricoh, result: .failed("synthetic"), transferRunning: false)
        XCTAssertEqual(fake.removed, ["GR_000000"])
        XCTAssertNil(keeper.joined[.ricoh])
    }

    func testSessionEndKeepsTheNetworkWhileThePageIsConnected() {
        let fake = FakeHotspots()
        let keeper = CameraNetworkKeeper(manager: fake, defaults: defaults)
        keeper.joinFinished(ssid: "OM_SYNTHETIC", camera: .olympus, result: .joined, transferRunning: false)
        XCTAssertNil(keeper.release(camera: .olympus, event: .sessionEnded, transferRunning: false, stillConnected: true))
        XCTAssertEqual(keeper.release(camera: .olympus, event: .sessionEnded, transferRunning: false, stillConnected: false), "OM_SYNTHETIC")
    }

    func testLeftoversFromAnEarlierRunAreForgottenAtLaunch() {
        let fake = FakeHotspots()
        CameraNetworkKeeper(manager: FakeHotspots(), defaults: defaults)
            .joinFinished(ssid: "GR_000000", camera: .ricoh, result: .joined, transferRunning: false)
        let relaunched = CameraNetworkKeeper(manager: fake, defaults: defaults)
        XCTAssertEqual(relaunched.joined[.ricoh], "GR_000000", "remembered across launches")
        relaunched.forgetLeftovers()
        XCTAssertEqual(fake.removed, ["GR_000000"])
        XCTAssertTrue(CameraNetworkKeeper(manager: fake, defaults: defaults).joined.isEmpty)
    }

    func testExplanationLine() {
        XCTAssertEqual(CameraNetworkPolicy.explanation(device: "iPad"),
                       "This iPad stays on the camera\u{2019}s Wi-Fi while photos copy, then leaves it.")
    }
}
