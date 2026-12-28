import XCTest
@testable import CameraTransfer

/// Auto-Transfer's states and words, how it makes way for the person's Connect or Import, where its
/// photos go, the shell's ring for screens with a main button, and the "Wi-Fi Cameras" row.
@MainActor
final class AutoTransferStatusTests: XCTestCase {
    private func facts(mode: AutoTransferMode = .standard, running: Bool = false,
                       phase: AutoTransferCoordinator.Phase = .idle, yielding: AutoTransferYieldPurpose? = nil,
                       userHasCamera: Bool = false, destination: WirelessDestination = .photos,
                       added: Int = 0, kept: Int = 0) -> AutoTransferWording.Facts {
        .init(mode: mode, isRunning: running, phase: phase, yielding: yielding, userHasCamera: userHasCamera,
              destination: destination, addedToPhotos: added, keptInApp: kept)
    }

    // MARK: State

    func testOffWhateverElse() {
        XCTAssertEqual(AutoTransferWording.state(facts(mode: .manual, running: true, phase: .polling)), .off)
    }

    func testNotRunningIsWaitingNotOn() {
        XCTAssertEqual(AutoTransferWording.state(facts()), .waitingForCamera)
        XCTAssertEqual(AutoTransferWording.sentence(.waitingForCamera), "Waiting for the camera to switch on.")
    }

    func testRunningStates() {
        XCTAssertEqual(AutoTransferWording.state(facts(running: true, phase: .connecting)), .connecting)
        XCTAssertEqual(AutoTransferWording.state(facts(running: true, phase: .retrying)), .retrying)
        XCTAssertEqual(AutoTransferWording.state(facts(running: true, phase: .polling, added: 3)),
                       .working(destination: .photos, addedToPhotos: 3, keptInApp: 0))
        XCTAssertEqual(AutoTransferWording.state(facts(running: true, phase: .transferring("R0000001.JPG"), added: 1)),
                       .working(destination: .photos, addedToPhotos: 1, keptInApp: 0))
    }

    func testMakingWayWinsWhileRunning() {
        XCTAssertEqual(AutoTransferWording.state(facts(running: true, phase: .transferring("a.JPG"), yielding: .importPhotos)),
                       .stoppingForYou(.importPhotos))
        XCTAssertEqual(AutoTransferWording.sentence(.stoppingForYou(.importPhotos)), "Stopping after the current photo, then importing.")
        XCTAssertEqual(AutoTransferWording.sentence(.stoppingForYou(.connect)), "Stopping after the current photo, then connecting.")
    }

    func testPausedForYouWhenThePersonHasTheCamera() {
        XCTAssertEqual(AutoTransferWording.state(facts(phase: .stopped(.forYou), userHasCamera: true)), .pausedForYou)
        XCTAssertEqual(AutoTransferWording.state(facts(phase: .stopped(.forYou))), .waitingForCamera)
    }

    func testEndedRunsKeepTheirReason() {
        XCTAssertEqual(AutoTransferWording.state(facts(phase: .paused("Paused: camera at 40%, auto-transfer needs above 75%."))),
                       .paused("Paused: camera at 40%, auto-transfer needs above 75%."))
        XCTAssertEqual(AutoTransferWording.state(facts(phase: .failed(.lost("x")))), .couldnt(.lost("x")))
        XCTAssertEqual(AutoTransferWording.state(facts(phase: .stopped(.byYou))), .stopped(.byYou))
        XCTAssertEqual(AutoTransferWording.state(facts(phase: .stopped(.background))), .stopped(.background))
    }

    // MARK: Words

    func testWorkingSentenceSaysWhereAndHowMany() {
        XCTAssertEqual(AutoTransferWording.sentence(.working(destination: .photos, addedToPhotos: 0, keptInApp: 0)),
                       "Adding new JPEGs to Photos \u{00B7} 0 added")
        XCTAssertEqual(AutoTransferWording.sentence(.working(destination: .appOnly, addedToPhotos: 0, keptInApp: 2)),
                       "Copying new JPEGs into this app \u{00B7} 2 copied")
        XCTAssertEqual(AutoTransferWording.counts(destination: .photos, addedToPhotos: 3, keptInApp: 2),
                       "3 added to Photos, 2 kept in this app")
    }

    func testNoDebugWordsOrSessionInAnySentence() {
        let states: [AutoTransferState] = [
            .off, .waitingForCamera, .pausedForYou, .connecting, .retrying,
            .working(destination: .photos, addedToPhotos: 1, keptInApp: 0),
            .working(destination: .appOnly, addedToPhotos: 0, keptInApp: 1),
            .stoppingForYou(.connect), .stoppingForYou(.importPhotos),
            .couldnt(.unreachable("timed out")), .couldnt(.lost("timed out")),
            .stopped(.byYou), .stopped(.forYou), .stopped(.background), .stopped(.turnedOff)
        ]
        for state in states {
            let text = AutoTransferWording.sentence(state) + " " + (AutoTransferWording.shortLabel(state) ?? "")
            for banned in ["session", "...", "app opened", "manual start", "camera switched on", "idle", "sent", "timed out"] {
                XCTAssertFalse(text.localizedCaseInsensitiveContains(banned), "\(state): \(text)")
            }
        }
    }

    func testShortLabels() {
        XCTAssertNil(AutoTransferWording.shortLabel(.off))
        XCTAssertEqual(AutoTransferWording.shortLabel(.waitingForCamera), "Auto-Transfer waiting")
        XCTAssertEqual(AutoTransferWording.shortLabel(.connecting), "Auto-Transfer running")
        XCTAssertEqual(AutoTransferWording.shortLabel(.working(destination: .photos, addedToPhotos: 2, keptInApp: 0)), "Auto-Transfer running")
        XCTAssertEqual(AutoTransferWording.shortLabel(.paused("x")), "Auto-Transfer paused")
        XCTAssertEqual(AutoTransferWording.shortLabel(.pausedForYou), "Auto-Transfer paused")
    }

    func testHeaderAddsNothingWhenOnButNotRunning() {
        XCTAssertNil(AutoTransferWording.headerSuffix(.waitingForCamera))
        XCTAssertNil(AutoTransferWording.headerSuffix(.off))
        XCTAssertNil(AutoTransferWording.headerSuffix(.working(destination: .photos, addedToPhotos: 1, keptInApp: 0)))
        XCTAssertEqual(AutoTransferWording.headerSuffix(.paused("x")), "Auto-Transfer paused")
    }

    func testSummarySaysWherePhotosGo() {
        XCTAssertTrue(AutoTransferWording.summary(mode: .standard, destination: .photos).contains("to Photos"))
        XCTAssertTrue(AutoTransferWording.summary(mode: .standard, destination: .appOnly).contains("into this app (not Photos)"))
        XCTAssertEqual(AutoTransferWording.summary(mode: .manual, destination: .photos), AutoTransferWording.sentence(.off))
    }

    func testBannerHasStopUntilItMakesWay() {
        let running = AutoTransferWording.banner(yielding: nil, userConnected: true)
        XCTAssertEqual(running.actionTitle, "Stop Auto-Transfer")
        XCTAssertEqual(running.message, "Auto-Transfer is using the camera. Import stops it after the current photo.")
        XCTAssertTrue(AutoTransferWording.banner(yielding: nil, userConnected: false).message.contains("Connect stops it"))
        let yielding = AutoTransferWording.banner(yielding: .importPhotos, userConnected: true)
        XCTAssertNil(yielding.actionTitle)
        XCTAssertEqual(yielding.message, "Stopping after the current photo, then importing.")
    }

    // MARK: Rules

    func testYieldNeverCutsAFile() {
        XCTAssertEqual(AutoTransferYieldRule.action(fileInFlight: true), .afterCurrentFile)
        XCTAssertEqual(AutoTransferYieldRule.action(fileInFlight: false), .stopNow)
    }

    func testDoesNotStartByItselfWhileThePersonHasTheCamera() {
        XCTAssertTrue(AutoTransferStartRule.mayStartByItself(mode: .standard, cameraReady: true, userHasCamera: false))
        XCTAssertFalse(AutoTransferStartRule.mayStartByItself(mode: .standard, cameraReady: true, userHasCamera: true))
        XCTAssertFalse(AutoTransferStartRule.mayStartByItself(mode: .manual, cameraReady: true, userHasCamera: false))
        XCTAssertFalse(AutoTransferStartRule.mayStartByItself(mode: .batterySaver, cameraReady: false, userHasCamera: false))
    }

    func testDestinationFollowsTheChoiceButNeverChangesSilently() {
        XCTAssertEqual(AutoTransferDestination.resolve(.init(destination: .appOnly, needsAsk: false)), .appOnly)
        XCTAssertEqual(AutoTransferDestination.resolve(.init(destination: .photos, needsAsk: false)), .photos)
        // An existing user who has not answered yet: Photos, as Auto-Transfer always did.
        XCTAssertEqual(AutoTransferDestination.resolve(.init(destination: .appOnly, needsAsk: true)), .photos)
    }

    func testOffOnChoiceKeepsTheThreshold() {
        XCTAssertEqual(AutoTransferChoice.mode(forThreshold: 25), .gonnaChargeSoon)
        XCTAssertEqual(AutoTransferChoice.mode(forThreshold: 75), .standard)
        XCTAssertEqual(AutoTransferChoice.mode(forThreshold: 90), .batterySaver)
        XCTAssertEqual(AutoTransferChoice.onMode(lastOn: .batterySaver), .batterySaver)
        XCTAssertEqual(AutoTransferChoice.onMode(lastOn: nil), .standard)
        XCTAssertEqual(AutoTransferChoice.onMode(lastOn: .manual), .standard)
        for threshold in AutoTransferChoice.thresholds {
            XCTAssertEqual(AutoTransferChoice.mode(forThreshold: threshold).threshold, threshold)
        }
        XCTAssertEqual(AutoTransferChoice.thresholdLabel(75), "75%")
    }

    func testYieldWhenNothingRunsActsAtOnce() {
        let coordinator = AutoTransferCoordinator(camera: .olympus)
        var ran = false
        coordinator.yield(for: .importPhotos) { ran = true }
        XCTAssertTrue(ran)
        XCTAssertNil(coordinator.yielding)
    }

    // MARK: Shell: the screen's main button comes before the pill

    func testMainButtonShrinksThePillToARing() {
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: false, hasUndo: false, hasActivity: true, screenHasMainButton: true), .hidden,
                       "nothing is drawn over a screen's main button")
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: false, hasUndo: false, hasActivity: true, screenHasMainButton: false), .pill)
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: false, hasUndo: false, hasActivity: false, screenHasMainButton: true), .hidden)
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: false, hasUndo: true, hasActivity: true, screenHasMainButton: true), .undoWithRing)
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: false, hasUndo: true, hasActivity: false, screenHasMainButton: true), .undo)
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: true, hasUndo: true, hasActivity: true, screenHasMainButton: true), .hidden)
    }

    func testMainButtonDeclarationsAreKeptPerScreen() {
        let screens = ShellMainButtonScreens()
        let first = UUID(), second = UUID()
        XCTAssertFalse(screens.any)
        screens.set(first, on: true)
        screens.set(second, on: true)
        screens.set(first, on: false)
        XCTAssertTrue(screens.any, "one screen leaving does not clear another's")
        screens.set(second, on: false)
        XCTAssertFalse(screens.any)
    }

    // MARK: Import home: Wi-Fi cameras are easy to find

    func testWiFiCamerasOpenWhileNothingIsConnected() {
        XCTAssertEqual(ImportFirstRunWording.wifiCamerasTitle, "Wi-Fi Cameras")
        XCTAssertTrue(ImportFirstRunWording.wifiCamerasOpenByDefault(connectedSources: 0, connectedCameras: 0))
        XCTAssertFalse(ImportFirstRunWording.wifiCamerasOpenByDefault(connectedSources: 1, connectedCameras: 0))
        XCTAssertFalse(ImportFirstRunWording.wifiCamerasOpenByDefault(connectedSources: 0, connectedCameras: 1))
    }
}

/// Joining a camera's Wi-Fi takes the device off its usual Wi-Fi: never silently, warned during a call.
final class CameraWiFiJoinGateTests: XCTestCase {
    private let call = CameraWiFiUsage(callActive: true, otherAudio: false)
    private let sound = CameraWiFiUsage(callActive: false, otherAudio: true)

    func testEveryCombination() {
        for requester in [CameraWiFiJoinRequester.person, .automatic] {
            for ask in [true, false] {
                for usage in [CameraWiFiUsage.idle, call, sound, CameraWiFiUsage(callActive: true, otherAudio: true)] {
                    let decision = CameraWiFiJoinGate.decide(requester: requester, usage: usage, askBeforeJoining: ask)
                    let expected: CameraWiFiJoinDecision
                    if usage.seemsBusy { expected = .askWithWarning }
                    else if requester == .person { expected = .allow }
                    else { expected = ask ? .ask : .allow }
                    XCTAssertEqual(decision, expected, "\(requester) ask \(ask) \(usage)")
                }
            }
        }
    }

    func testAutomaticNeverJoinsSilentlyByDefault() {
        XCTAssertEqual(CameraWiFiJoinGate.decide(requester: .automatic, usage: .idle, askBeforeJoining: true), .ask)
        XCTAssertTrue(CameraWiFiJoinGate.askBeforeJoining(UserDefaults(suiteName: "gate-\(UUID().uuidString)")!))
    }

    func testAPersonOnACallGetsOneConfirmation() {
        XCTAssertEqual(CameraWiFiJoinGate.decide(requester: .person, usage: call, askBeforeJoining: false), .askWithWarning)
        XCTAssertEqual(CameraWiFiJoinGate.decide(requester: .person, usage: .idle, askBeforeJoining: true), .allow)
    }

    func testNotNowIsNotANag() {
        XCTAssertTrue(CameraWiFiJoinGate.mayAskByItself(declined: false, trigger: .appOpened))
        XCTAssertFalse(CameraWiFiJoinGate.mayAskByItself(declined: true, trigger: .appOpened))
        XCTAssertTrue(CameraWiFiJoinGate.mayAskByItself(declined: true, trigger: .cameraWoke))
    }

    func testWording() {
        XCTAssertNil(CameraWiFiJoinGate.prompt(decision: .allow, camera: "GR IV", device: "iPad", usage: .idle))
        let ask = CameraWiFiJoinGate.prompt(decision: .ask, camera: "Ricoh GR IV", device: "iPad", usage: .idle)
        XCTAssertEqual(ask?.message, "Ricoh GR IV is ready. Join its Wi-Fi to copy new photos? This iPad will be off the internet until it finishes.")
        XCTAssertEqual(ask?.primary, "Join and Copy")
        XCTAssertEqual(ask?.secondary, "Not Now")
        XCTAssertEqual(ask?.primaryJoins, true)
        let warn = CameraWiFiJoinGate.prompt(decision: .askWithWarning, camera: "Ricoh GR IV", device: "iPhone", usage: call)
        XCTAssertEqual(warn?.message, "You seem to be on a call. Joining the camera\u{2019}s Wi-Fi would cut the call\u{2019}s internet. This iPhone will be off your Wi-Fi until it finishes.")
        XCTAssertEqual(warn?.primary, "Wait")
        XCTAssertEqual(warn?.secondary, "Join Anyway")
        XCTAssertEqual(warn?.primaryJoins, false)
        let other = CameraWiFiJoinGate.prompt(decision: .askWithWarning, camera: "X", device: "iPad", usage: sound)
        XCTAssertTrue(other?.message.hasPrefix("Another app is playing or recording sound") == true)
        // Never claims to know about other apps' network use.
        for text in [ask?.message, warn?.message, other?.message].compactMap({ $0 }) {
            XCTAssertFalse(text.localizedCaseInsensitiveContains("not in use"))
            XCTAssertFalse(text.localizedCaseInsensitiveContains("no app is using"))
        }
    }
}

/// The repeated "Unable to join the network" alerts: after a failed join nothing is tried by itself.
@MainActor
final class CameraWiFiJoinRetryTests: XCTestCase {
    func testAFailedJoinBlocksEveryAutomaticTry() {
        for trigger in [CameraWiFiAutoTrigger.appOpened, .cameraWoke] {
            for declined in [false, true] {
                XCTAssertFalse(CameraWiFiJoinGate.mayTryByItself(trigger: trigger, declined: declined, failedUntilAsked: true, onScreen: true),
                               "\(trigger) declined \(declined)")
            }
        }
    }

    func testCameraWakeInAFailedStateDoesNotJoin() {
        XCTAssertFalse(CameraWiFiJoinGate.mayTryByItself(trigger: .cameraWoke, declined: false, failedUntilAsked: true, onScreen: true))
        XCTAssertTrue(CameraWiFiJoinGate.mayTryByItself(trigger: .cameraWoke, declined: false, failedUntilAsked: false, onScreen: true))
    }

    func testNeverFromAnotherTabOrScreen() {
        XCTAssertFalse(CameraWiFiJoinGate.mayTryByItself(trigger: .appOpened, declined: false, failedUntilAsked: false, onScreen: false))
        XCTAssertFalse(CameraWiFiJoinGate.mayTryByItself(trigger: .cameraWoke, declined: false, failedUntilAsked: false, onScreen: false))
        XCTAssertTrue(CameraWiFiJoinGate.mayTryByItself(trigger: .appOpened, declined: false, failedUntilAsked: false, onScreen: true))
    }

    func testOnlyThePersonClearsTheFailure() {
        let model = CameraBrowserViewModel(camera: .olympus)
        model.autoTransferCouldNotReachCamera()
        XCTAssertTrue(model.joinFailedUntilAsked)
        model.appBecameActive()   // the alert's own inactive → active
        XCTAssertTrue(model.joinFailedUntilAsked, "coming back to the app is not asking")
        XCTAssertFalse(model.autoTransfer.isRunning)
        var ran = false
        model.askToJoinCameraWiFi(.person) { ran = true }
        XCTAssertFalse(model.joinFailedUntilAsked)
        // On a call the person gets one confirmation instead; otherwise it runs at once.
        XCTAssertTrue(ran || model.joinPrompt != nil)
    }

    func testFailedWording() {
        XCTAssertEqual(AutoTransferWording.sentence(.couldnt(.unreachable("x"))), "Couldn\u{2019}t join the camera\u{2019}s Wi-Fi.")
        XCTAssertEqual(AutoTransferWording.shortLabel(.couldnt(.unreachable("x"))), "Couldn\u{2019}t join the camera\u{2019}s Wi-Fi.")
        XCTAssertEqual(CameraWiFiJoinGate.tryAgain, "Try Again")
    }

    func testThePillNeverRepeatsTheScreensOwnWork() {
        XCTAssertFalse(ShellAccessoryPolicy.showsInSlot(.cull, onTab: .cull))
        XCTAssertTrue(ShellAccessoryPolicy.showsInSlot(.cull, onTab: .importer))
        XCTAssertFalse(ShellAccessoryPolicy.showsInSlot(.importList, onTab: .importer))
    }
}

/// After the merge with the network keeper and the one-request join: no automatic retry anywhere.
@MainActor
final class CameraWiFiJoinMergeTests: XCTestCase {
    private final class FakeHotspots: HotspotConfigurationRemoving {
        var removed: [String] = []
        func removeConfiguration(forSSID ssid: String) { removed.append(ssid) }
    }

    func testOnlyASilentPendingRefusalIsAskedAgainOnce() {
        XCTAssertTrue(CameraWiFiJoinGate.asksAgain(afterFailure: HotspotJoiner.pendingReason, attempt: 1))
        XCTAssertFalse(CameraWiFiJoinGate.asksAgain(afterFailure: HotspotJoiner.pendingReason, attempt: 2))
        XCTAssertFalse(CameraWiFiJoinGate.asksAgain(afterFailure: "Unable to join the network.", attempt: 1))
        XCTAssertFalse(CameraWiFiJoinGate.asksAgain(afterFailure: "", attempt: 1))
    }

    func testEnteringTheNoRetryStateForgetsTheCamerasNetwork() {
        let suite = "merge-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let fake = FakeHotspots()
        let keeper = CameraNetworkKeeper(manager: fake, defaults: defaults)
        let model = CameraBrowserViewModel(camera: .olympus)
        model.networkKeeper = keeper
        keeper.prepareJoin(ssid: "CAM-TEST")
        keeper.joinFinished(ssid: "CAM-TEST", camera: .olympus, result: .joined, transferRunning: false)
        fake.removed = []
        model.autoTransferCouldNotReachCamera()
        XCTAssertTrue(model.joinFailedUntilAsked)
        XCTAssertEqual(fake.removed, ["CAM-TEST"])
    }
}
