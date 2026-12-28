import XCTest
import SwiftUI
import Photos
@testable import CameraTransfer

/// Guards for the layout and wording fixes of the screen QA sweep.
@MainActor
final class UIFixesLayoutTests: XCTestCase {
    // MARK: B1: the shell's slot never covers an immersive workspace

    func testImmersiveWorkspaceHidesTheWholeSlot() {
        for undo in [false, true] {
            for activity in [false, true] {
                XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: true, hasUndo: undo, hasActivity: activity), .hidden,
                               "undo \(undo), activity \(activity)")
            }
        }
    }

    func testSlotPriorityOutsideWorkspaces() {
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: false, hasUndo: false, hasActivity: false), .hidden)
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: false, hasUndo: false, hasActivity: true), .pill)
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: false, hasUndo: true, hasActivity: false), .undo)
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: false, hasUndo: true, hasActivity: true), .undoWithRing)
    }

    func testOnlyASelectingLibraryForcesImmersive() {
        XCTAssertTrue(ShellAccessoryPolicy.isImmersive(tab: .onDevice, librarySelecting: true))
        XCTAssertFalse(ShellAccessoryPolicy.isImmersive(tab: .onDevice, librarySelecting: false))
        XCTAssertFalse(ShellAccessoryPolicy.isImmersive(tab: .cull, librarySelecting: true))
        XCTAssertFalse(ShellAccessoryPolicy.isImmersive(tab: .importer, librarySelecting: true))
    }

    // MARK: Major 8: bottom actions scroll with the content from AX3

    func testBottomActionsArePinnedBelowAX3Only() {
        XCTAssertTrue(BottomActionLayout.pins(.large))
        XCTAssertTrue(BottomActionLayout.pins(.xxxLarge))
        XCTAssertTrue(BottomActionLayout.pins(.accessibility2))
        XCTAssertFalse(BottomActionLayout.pins(.accessibility3))
        XCTAssertFalse(BottomActionLayout.pins(.accessibility5))
    }

    // MARK: Major 1: one action, the same words

    func testCardButtonUsesTheRootButtonsWords() {
        XCTAssertEqual(ImportButtonWording.label(verb: "Import", count: 46, more: false),
                       ImportRootAction.importNew(photos: 46, videos: 0).label)
        XCTAssertEqual(ImportButtonWording.label(verb: "Import", count: 1, more: false), "Import 1 Photo")
        XCTAssertEqual(ImportButtonWording.label(verb: "Queue", count: 3, more: true), "Queue 3 Photos\u{2026}")
    }

    // MARK: Major 2: the In Progress row repeats the card's status word

    func testInProgressRowRepeatsUnfinishedStates() {
        for status: StatusKind in [.needsYou, .partlyDone, .paused, .stopped, .couldnt] {
            XCTAssertTrue(ImportInProgressWording.usesCardStatus(status), status.rawValue)
        }
        for status: StatusKind in [.done, .nothingNew, .running, .preparing, .waiting] {
            XCTAssertFalse(ImportInProgressWording.usesCardStatus(status), status.rawValue)
        }
    }

    // MARK: Major 3: the app's own "Add only" mode points to the app's own setting

    func testAddOnlyModeOffersTheAppsOwnSetting() {
        let lines = FullLibraryGateWording.lines(feature: "Changing capture times", mode: .addOnly, status: .authorized, appName: "App")
        let text = lines.joined(separator: " ")
        // The names the Settings page shows for the two modes (the old names "Add only" and "Full library (offline)" are gone).
        XCTAssertTrue(text.contains(PhotoAccessMode.addOnly.label))
        XCTAssertTrue(text.contains(PhotoAccessMode.fullLibrary.label))
        XCTAssertFalse(text.contains("Full library (offline)"))
        XCTAssertTrue(text.contains("Photos Access & Saving"))
        XCTAssertFalse(text.contains("iOS Settings"))
        XCTAssertEqual(FullLibraryGateWording.action(mode: .addOnly, status: .authorized), .enable("Turn On Full Access"))
        XCTAssertTrue(LTAccessWording.message(mode: .addOnly, status: .authorized, appName: "App").contains("Photos Access & Saving"))
    }

    func testIOSSettingsOnlyWhenIOSAccessIsMissing() {
        for status: PHAuthorizationStatus in [.limited, .denied] {
            let lines = FullLibraryGateWording.lines(feature: "Matching locations", mode: .fullLibrary, status: status, appName: "App")
            XCTAssertTrue(lines.joined().contains("iOS Settings"))
            XCTAssertEqual(FullLibraryGateWording.action(mode: .fullLibrary, status: status), .openSettings("Open iOS Settings"))
        }
        XCTAssertTrue(FullLibraryGateWording.lines(feature: "X", mode: .fullLibrary, status: .authorized, appName: "App").isEmpty)
        XCTAssertNil(FullLibraryGateWording.action(mode: .fullLibrary, status: .authorized))
    }

    // MARK: Minors: plurals and byte counts

    func testCountsAndBytes() {
        XCTAssertEqual(CountText.of(1, "file"), "1 file")
        XCTAssertEqual(CountText.of(2, "file"), "2 files")
        XCTAssertEqual(CountText.of(1, "candidate"), "1 candidate")
        XCTAssertFalse(ByteText.string(0).localizedCaseInsensitiveContains("zero"))
        XCTAssertTrue(ByteText.string(0).contains("0"))
        XCTAssertFalse(ImportPinnedWording.bytes(done: 0, total: 0).localizedCaseInsensitiveContains("zero"))
    }
}

/// The Photos access gate names iOS Settings once, on the line that says where to go.
final class FullLibraryGateSettingsOnceTests: XCTestCase {
    func testIOSSettingsIsNamedOnce() {
        for status in [PHAuthorizationStatus.denied, .restricted, .limited] {
            let text = FullLibraryGateWording.lines(feature: "Matching locations", mode: .fullLibrary, status: status, appName: "App")
                .joined(separator: " ")
            XCTAssertEqual(text.components(separatedBy: "iOS Settings").count - 1, 1, text)
        }
    }
}
