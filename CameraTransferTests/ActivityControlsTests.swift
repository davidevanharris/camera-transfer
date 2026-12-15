import XCTest
@testable import CameraTransfer

/// The activity pill's import controls: when they show and what they are called.
final class ActivityControlsTests: XCTestCase {
    private func item(_ kind: ActivityKind = .cardImport, source: ActivitySource = .model, status: StatusKind = .running,
                      instance: String = "") -> ActivityItem {
        ActivityItem(kind: kind, source: source, instance: instance, title: "Importing 12 of 80", detail: nil, progress: 0.15,
                     status: status, place: .importList, startedAt: Date(timeIntervalSince1970: 1_765_000_000))
    }

    func testARunningImportOffersPauseThenEnd() {
        XCTAssertEqual(ActivityControls.controls(for: item()), [.pause, .endImport])
        XCTAssertEqual(ActivityControls.controls(for: item(.addingToPhotos)), [.pause, .endImport])
    }

    func testAPausedImportOffersResumeThenEnd() {
        XCTAssertEqual(ActivityControls.controls(for: item(status: .paused)), [.resume, .endImport])
    }

    func testFinishedAndNeedsYouStatesOfferNothing() {
        for status in [StatusKind.done, .partlyDone, .stopped, .nothingNew, .couldnt, .needsYou] {
            XCTAssertEqual(ActivityControls.controls(for: item(status: status)), [], "\(status)")
        }
    }

    func testOtherKindsAndReportersOfferNothing() {
        XCTAssertEqual(ActivityControls.controls(for: item(.backup)), [])
        XCTAssertEqual(ActivityControls.controls(for: item(.cullImport)), [])
        XCTAssertEqual(ActivityControls.controls(for: item(.wifiDownload, instance: "gr")), [])
        // Background-task and keep-awake reports do not know the importer's session.
        XCTAssertEqual(ActivityControls.controls(for: item(source: .backgroundWork)), [])
        XCTAssertEqual(ActivityControls.controls(for: item(source: .keepAwake)), [])
    }

    func testThePillShowsControlsOnlyForASingleActivity() {
        XCTAssertEqual(ActivityControls.controls(forPill: [item()]), [.pause, .endImport])
        XCTAssertEqual(ActivityControls.controls(forPill: [item(), item(.backup)]), [])
        XCTAssertEqual(ActivityControls.controls(forPill: []), [])
    }

    func testOnlyEndingAsksFirst() {
        XCTAssertTrue(ActivityControl.endImport.asksFirst)
        XCTAssertFalse(ActivityControl.pause.asksFirst)
        XCTAssertFalse(ActivityControl.resume.asksFirst)
    }

    func testWording() {
        XCTAssertEqual(ActivityControl.endImport.title, "End Import\u{2026}")
        XCTAssertEqual(ActivityControl.pause.title, "Pause")
        XCTAssertEqual(ActivityControl.resume.title, "Resume")
        XCTAssertEqual(ActivityControl.resume.accessibilityLabel, "Resume Import")
        XCTAssertEqual(ActivityControls.pausedTitle(left: 22), "Paused \u{00B7} 22 left to import")
        XCTAssertEqual(ActivityControls.pausedTitle(left: 0), "Paused")
    }

    @MainActor
    func testAPausedItemKeepsShowingOnThePillUntilEnded() {
        let center = ActivityCenter()
        center.sync(source: .model, items: [item(status: .paused)])
        XCTAssertEqual(center.activities.map(\.status), [.paused])
        center.sync(source: .model, items: [])
        XCTAssertTrue(center.activities.isEmpty)
    }
}
