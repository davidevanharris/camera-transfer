import XCTest
@testable import CameraTransfer

/// The owner's rule: the app never switches Wi-Fi without the person asking in that moment, and the
/// iOS "Unable to join the network" alert shows at most once per thing the person did.
@MainActor
final class CameraWiFiJoinCoordinatorTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "CameraWiFiJoinCoordinatorTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    /// Counts the requests that would reach iOS; answers with `answers` in turn (then `.joined`).
    @MainActor private final class FakeJoin {
        var calls: [String] = []
        var answers: [HotspotJoinResult] = []
        var hold: CheckedContinuation<Void, Never>?
        var holdNext = false

        func join(_ ssid: String) async -> HotspotJoinResult {
            calls.append(ssid)
            if holdNext {
                holdNext = false
                await withCheckedContinuation { hold = $0 }
            }
            return answers.isEmpty ? .joined : answers.removeFirst()
        }
    }

    private final class FakeHotspots: HotspotConfigurationRemoving {
        var removed: [String] = []
        var configured: [String]?
        func removeConfiguration(forSSID ssid: String) { removed.append(ssid) }
        func configuredSSIDs() async -> [String]? { configured }
    }

    private func model(_ camera: CameraModel, _ coordinator: CameraWiFiJoinCoordinator, _ fake: FakeJoin) -> CameraBrowserViewModel {
        let model = CameraBrowserViewModel(camera: camera)
        model.joinCoordinator = coordinator
        model.networkKeeper = CameraNetworkKeeper(manager: FakeHotspots(), defaults: defaults)
        model.hotspotJoin = { ssid, _, _ in await fake.join(ssid) }
        return model
    }

    // MARK: Permits

    /// With "Ask before joining" on, an automatic try reaches iOS only after "Join and Copy".
    func testWithAskOnNothingJoinsBeforeTheAnswer() async {
        let fake = FakeJoin()
        let page = model(.ricoh, CameraWiFiJoinCoordinator(defaults: defaults), fake)
        var ran = false
        page.askToJoinCameraWiFi(.automatic, usage: .idle, askBeforeJoining: true) { ran = true }
        XCTAssertFalse(ran)
        XCTAssertNotNil(page.joinPrompt)
        XCTAssertNil(page.joinPermit)
        // Any code that tries to join now is refused before iOS is asked.
        let refused = await page.joinCameraWiFi(ssid: "CAM-A", passphrase: nil)
        XCTAssertEqual(refused, .failed(CameraWiFiJoinCoordinator.noPermitReason))
        XCTAssertEqual(fake.calls, [])
        page.answerJoinPrompt(join: true)
        XCTAssertTrue(ran)
        XCTAssertEqual(page.joinPermit, .promptAnswered)
        let joined = await page.joinCameraWiFi(ssid: "CAM-A", passphrase: nil)
        XCTAssertEqual(joined, .joined)
        XCTAssertEqual(fake.calls, ["CAM-A"])
        // The answer was used up: a later request needs a new one.
        let again = await page.joinCameraWiFi(ssid: "CAM-A", passphrase: nil)
        XCTAssertEqual(again, .failed(CameraWiFiJoinCoordinator.noPermitReason))
        XCTAssertEqual(fake.calls.count, 1)
    }

    func testNotNowGivesNoPermit() async {
        let fake = FakeJoin()
        let page = model(.ricoh, CameraWiFiJoinCoordinator(defaults: defaults), fake)
        page.askToJoinCameraWiFi(.automatic, usage: .idle, askBeforeJoining: true) {}
        page.answerJoinPrompt(join: false)
        _ = await page.joinCameraWiFi(ssid: "CAM-A", passphrase: nil)
        XCTAssertEqual(fake.calls, [])
    }

    /// Only "Ask before joining" turned off lets an automatic join go without a question.
    func testOnlyAskOffJoinsAutomaticallyWithoutAQuestion() {
        let page = model(.ricoh, CameraWiFiJoinCoordinator(defaults: defaults), FakeJoin())
        var ran = false
        page.askToJoinCameraWiFi(.automatic, usage: .idle, askBeforeJoining: false) { ran = true }
        XCTAssertTrue(ran)
        XCTAssertEqual(page.joinPermit, .askTurnedOff)
    }

    /// The only place that asks iOS to join is the permit-checked `joinCameraWiFi`.
    func testTheJoinAPIIsCalledFromOnePlaceOnly() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer")
        var applyFiles: [String] = []
        var joinCallers: [String] = []
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains(".apply(configuration") { applyFiles.append(file.lastPathComponent) }
            if text.contains("HotspotJoiner.join(") { joinCallers.append(file.lastPathComponent) }
        }
        XCTAssertEqual(applyFiles, ["HotspotJoiner.swift"])
        XCTAssertEqual(joinCallers, ["CameraBrowserViewModel.swift"])
        let page = try String(contentsOf: root.appendingPathComponent("UI/CameraBrowserViewModel.swift"), encoding: .utf8)
        XCTAssertEqual(page.components(separatedBy: "HotspotJoiner.join(").count - 1, 1, "only the hotspotJoin default")
        XCTAssertEqual(page.components(separatedBy: "await hotspotJoin(").count - 1, 1, "only inside joinCameraWiFi")
    }

    // MARK: One alert per tap

    /// iOS's silent `pending` refusal may be asked once more; nothing after that without a new tap.
    func testAtMostTwoRequestsPerTapAndOnlyAfterASilentRefusal() async {
        let fake = FakeJoin()
        fake.answers = [.failed(HotspotJoiner.pendingReason), .failed(HotspotJoiner.pendingReason)]
        let page = model(.djiAction6, CameraWiFiJoinCoordinator(defaults: defaults), fake)
        page.askToJoinCameraWiFi(.person, usage: .idle, askBeforeJoining: true) {}
        _ = await page.joinCameraWiFi(ssid: "CAM-D", passphrase: "x")
        _ = await page.joinCameraWiFi(ssid: "CAM-D", passphrase: "x")
        _ = await page.joinCameraWiFi(ssid: "CAM-D", passphrase: "x")
        XCTAssertEqual(fake.calls.count, 2)
        XCTAssertTrue(page.joinFailedUntilAsked)
    }

    func testAnAlertedFailureEndsTheTap() async {
        let fake = FakeJoin()
        fake.answers = [.failed(HotspotJoiner.notJoinedReason)]
        let page = model(.ricoh, CameraWiFiJoinCoordinator(defaults: defaults), fake)
        page.askToJoinCameraWiFi(.person, usage: .idle, askBeforeJoining: true) {}
        _ = await page.joinCameraWiFi(ssid: "CAM-A", passphrase: nil)
        _ = await page.joinCameraWiFi(ssid: "CAM-A", passphrase: nil)
        XCTAssertEqual(fake.calls.count, 1)
    }

    // MARK: (1) Kept across launches

    func testAFailureSurvivesARelaunchAndOnlyThePersonClearsIt() async {
        let fake = FakeJoin()
        fake.answers = [.failed(HotspotJoiner.notJoinedReason)]
        let page = model(.ricoh, CameraWiFiJoinCoordinator(defaults: defaults), fake)
        page.askToJoinCameraWiFi(.person, usage: .idle, askBeforeJoining: true) {}
        _ = await page.joinCameraWiFi(ssid: "CAM-A", passphrase: nil)
        // The next launch: new objects, same stored state.
        let relaunched = CameraWiFiJoinCoordinator(defaults: defaults)
        XCTAssertTrue(relaunched.isFailedUntilAsked(.ricoh))
        XCTAssertFalse(relaunched.mayTryByItself(.ricoh))
        XCTAssertFalse(relaunched.mayTryByItself(.djiAction6), "no camera tries by itself while a failure waits")
        let next = model(.ricoh, relaunched, fake)
        XCTAssertTrue(next.joinFailedUntilAsked)
        next.appBecameActive()
        XCTAssertFalse(next.autoTransfer.isRunning)
        XCTAssertNil(next.joinPrompt)
        XCTAssertEqual(fake.calls.count, 1)
        // The person's Try Again clears it.
        next.askToJoinCameraWiFi(.person, usage: .idle, askBeforeJoining: true) {}
        XCTAssertFalse(relaunched.isFailedUntilAsked(.ricoh))
    }

    func testASuccessfulJoinClearsTheFailure() async {
        let coordinator = CameraWiFiJoinCoordinator(defaults: defaults)
        coordinator.setFailedUntilAsked(.ricoh, true)
        XCTAssertTrue(coordinator.begin(.ricoh, permit: .personTapped))
        coordinator.finish(.ricoh, joined: true)
        XCTAssertFalse(coordinator.isFailedUntilAsked(.ricoh))
    }

    func testPairingAgainClearsTheFailure() {
        CameraWiFiJoinFailures.set(.djiAction6, failed: true, defaults)
        DJIIdentityStore.setMediaPaired(false, defaults)
        XCTAssertTrue(CameraWiFiJoinFailures.isFailed(.djiAction6, defaults))
        DJIIdentityStore.setMediaPaired(true, defaults)
        XCTAssertFalse(CameraWiFiJoinFailures.isFailed(.djiAction6, defaults))
    }

    // MARK: (2) A lost camera

    func testALostCameraIsNotTriedAgainAfterARelaunch() {
        let page = model(.ricoh, CameraWiFiJoinCoordinator(defaults: defaults), FakeJoin())
        page.autoTransferCouldNotReachCamera()
        XCTAssertTrue(CameraWiFiJoinCoordinator(defaults: defaults).isFailedUntilAsked(.ricoh))
    }

    /// Cameras joined by the person in Settings are not held back across launches (nothing to join).
    func testACameraJoinedInSettingsKeepsItsFailureForThisRunOnly() {
        let page = model(.olympus, CameraWiFiJoinCoordinator(defaults: defaults), FakeJoin())
        page.autoTransferCouldNotReachCamera()
        XCTAssertTrue(page.joinFailedUntilAsked)
        XCTAssertFalse(CameraWiFiJoinFailures.anyFailed(defaults))
    }

    // MARK: (3) One join at a time

    func testOneJoinAtATimeAcrossCameras() async {
        let coordinator = CameraWiFiJoinCoordinator(defaults: defaults)
        let fake = FakeJoin()
        let ricoh = model(.ricoh, coordinator, fake)
        let dji = model(.djiAction6, coordinator, fake)
        ricoh.askToJoinCameraWiFi(.person, usage: .idle, askBeforeJoining: true) {}
        dji.askToJoinCameraWiFi(.person, usage: .idle, askBeforeJoining: true) {}
        fake.holdNext = true
        let first = Task { await ricoh.joinCameraWiFi(ssid: "CAM-R", passphrase: nil) }
        while fake.hold == nil { await Task.yield() }
        XCTAssertEqual(coordinator.joining, .ricoh)
        let second = await dji.joinCameraWiFi(ssid: "CAM-D", passphrase: "x")
        XCTAssertEqual(second, .failed(CameraWiFiJoinCoordinator.busyReason))
        XCTAssertEqual(fake.calls, ["CAM-R"])
        fake.hold?.resume()
        let firstResult = await first.value
        XCTAssertEqual(firstResult, .joined)
        XCTAssertNil(coordinator.joining)
        XCTAssertFalse(coordinator.isFailedUntilAsked(.djiAction6), "a refusal for being busy is not a failure")
    }

    func testNoPermitNoJoin() {
        let coordinator = CameraWiFiJoinCoordinator(defaults: defaults)
        XCTAssertFalse(coordinator.begin(.ricoh, permit: nil))
        XCTAssertNil(coordinator.joining)
        XCTAssertTrue(coordinator.begin(.ricoh, permit: .askTurnedOff))
        XCTAssertFalse(coordinator.mayTryByItself(.djiAction6), "not while another join runs")
    }

    /// Two cameras ready by themselves: both ask, even with "Ask" off; picking one takes the other back.
    func testTwoCamerasReadyAskWhichOne() {
        XCTAssertEqual(CameraWiFiJoinGate.decide(requester: .automatic, usage: .idle, askBeforeJoining: false, otherCameraReady: true), .ask)
        XCTAssertEqual(CameraWiFiJoinGate.decide(requester: .automatic, usage: .idle, askBeforeJoining: false, otherCameraReady: false), .allow)
        XCTAssertEqual(CameraWiFiJoinGate.decide(requester: .person, usage: .idle, askBeforeJoining: true, otherCameraReady: true), .allow)
        let coordinator = CameraWiFiJoinCoordinator(defaults: defaults)
        let ricoh = model(.ricoh, coordinator, FakeJoin())
        let dji = model(.djiAction6, coordinator, FakeJoin())
        var ricohRan = false
        var djiRan = false
        ricoh.askToJoinCameraWiFi(.automatic, usage: .idle, askBeforeJoining: false, otherCameraReady: true) { ricohRan = true }
        dji.askToJoinCameraWiFi(.automatic, usage: .idle, askBeforeJoining: false, otherCameraReady: true) { djiRan = true }
        XCTAssertNotNil(ricoh.joinPrompt)
        XCTAssertNotNil(dji.joinPrompt)
        XCTAssertFalse(ricohRan || djiRan, "neither joins before the person picks")
        dji.answerJoinPrompt(join: true)
        XCTAssertTrue(djiRan)
        XCTAssertTrue(coordinator.begin(.djiAction6, permit: dji.joinPermit))
        XCTAssertNil(ricoh.joinPrompt, "the other camera's question is taken back")
        XCTAssertFalse(ricohRan)
    }

    // MARK: (4) The kept join

    /// The name is written down before iOS is asked, so a launch after the app was ended mid-join or
    /// mid-transfer forgets it; at launch every network this app configured is forgotten too.
    func testANetworkIsForgottenAtLaunchEvenIfTheAppEndedMidJoin() async {
        let fake = FakeHotspots()
        let keeper = CameraNetworkKeeper(manager: fake, defaults: defaults)
        keeper.prepareJoin(ssid: "CAM-A", camera: .ricoh)
        // The app is ended here, before iOS answered.
        let relaunched = CameraNetworkKeeper(manager: fake, defaults: defaults)
        fake.removed = []
        relaunched.forgetLeftovers()
        XCTAssertEqual(fake.removed, ["CAM-A"])
        fake.removed = []
        fake.configured = ["CAM-OLD", "CAM-NOW"]
        relaunched.prepareJoin(ssid: "CAM-NOW", camera: .djiAction6)
        fake.removed = []
        let forgotten = await relaunched.forgetEveryLeftover()
        XCTAssertEqual(forgotten, ["CAM-OLD"], "a join of this run is kept")
        XCTAssertEqual(fake.removed, ["CAM-OLD"])
    }
}
