import XCTest
import UIKit
@testable import CameraTransfer

/// The Learn tab: its place in the tab bar, its name and symbol, restoring it, its shortcut, and when the
/// Learn home screen starts work by itself.
@MainActor
final class LearnTabTests: XCTestCase {
    func testLearnIsTheLastTab() {
        XCTAssertEqual(AppTab.allCases, [.home, .importer, .cull, .onDevice, .learn])
    }

    func testTitleAndSymbol() {
        XCTAssertEqual(AppTab.learn.title, "Learn")
        XCTAssertEqual(AppTab.learn.title, LearnWording.title, "the tab and the screen have one name")
        XCTAssertEqual(AppTab.learn.symbol, "graduationcap")
        XCTAssertNotNil(UIImage(systemName: AppTab.learn.symbol), "the symbol exists")
        XCTAssertEqual(Set(AppTab.allCases.map(\.title)).count, AppTab.allCases.count, "every tab has its own name")
        XCTAssertEqual(Set(AppTab.allCases.map(\.symbol)).count, AppTab.allCases.count, "every tab has its own symbol")
    }

    func testRestoredAndStored() {
        XCTAssertEqual(AppTab.learn.rawValue, "learn")
        XCTAssertEqual(AppTab.restored(from: "learn"), .learn)
        XCTAssertEqual(AppTab.restored(from: AppTab.learn.rawValue), .learn)
        // The values stored before the Learn tab existed still mean what they meant.
        XCTAssertEqual(AppTab.restored(from: "library"), .onDevice)
        XCTAssertEqual(AppTab.restored(from: "cameras"), .importer)
        XCTAssertEqual(AppTab.restored(from: "Learn"), .home, "stored values are exact")
    }

    func testKeyboardShortcut() {
        XCTAssertEqual(ShellShortcut.learnTab.keys, "⌘4")
        XCTAssertEqual(ShellShortcut.learnTab.title, "Go to Learn")
        XCTAssertEqual(Set(ShellShortcut.allCases.map(\.keys)).count, ShellShortcut.allCases.count, "no key is used twice")
    }

    func testLearnIsNeverTheOwnerOfAnActivity() {
        for place in [ActivityPlace.importList, .cull, .onDevice] {
            XCTAssertNotEqual(AppModel.tab(for: place), .learn)
            XCTAssertTrue(ShellAccessoryPolicy.showsInSlot(place, onTab: .learn), "work shows in the slot on Learn")
        }
        XCTAssertFalse(ShellAccessoryPolicy.isImmersive(tab: .learn, librarySelecting: true))
    }

    func testTabNeverStartsTheFirstPhotoReadByItself() {
        // First time on the tab: no read until the person taps Read Photo Details.
        XCTAssertFalse(LearnHomeView.readsOnAppear(isTabRoot: true, isSample: false, hasPhotos: false, readThisRun: false))
        // Read before: new photos once per run.
        XCTAssertTrue(LearnHomeView.readsOnAppear(isTabRoot: true, isSample: false, hasPhotos: true, readThisRun: false))
        XCTAssertFalse(LearnHomeView.readsOnAppear(isTabRoot: true, isSample: false, hasPhotos: true, readThisRun: true))
        // Pushed from Settings, Import or Cull: as before, each time it opens.
        XCTAssertTrue(LearnHomeView.readsOnAppear(isTabRoot: false, isSample: false, hasPhotos: false, readThisRun: true))
        // Sample mode never reads.
        XCTAssertFalse(LearnHomeView.readsOnAppear(isTabRoot: true, isSample: true, hasPhotos: true, readThisRun: false))
        XCTAssertFalse(LearnHomeView.readsOnAppear(isTabRoot: false, isSample: true, hasPhotos: true, readThisRun: false))
    }

    func testTabNeverCoversItselfWithTheQuiz() {
        let fresh = LearnAnswers()
        XCTAssertFalse(LearnHomeView.opensQuizOnAppear(isTabRoot: true, isSample: false, answers: fresh))
        XCTAssertTrue(LearnHomeView.opensQuizOnAppear(isTabRoot: false, isSample: false, answers: fresh))
        var skipped = fresh
        skipped.skipped = true
        XCTAssertFalse(LearnHomeView.opensQuizOnAppear(isTabRoot: false, isSample: false, answers: skipped))
        XCTAssertFalse(LearnHomeView.opensQuizOnAppear(isTabRoot: false, isSample: true, answers: fresh))
    }

    func testWording() {
        XCTAssertEqual(LearnWording.practiceHeader, "Practice")
        XCTAssertFalse(LearnWording.emptyMessage.isEmpty)
        XCTAssertTrue(LearnWording.emptyMessage.contains("Nothing leaves this device"))
    }

    /// Only a PDF file is taken as a manual; anything else the app is asked to open is left alone.
    func testOnlyPDFFilesAreManuals() throws {
        let folder = FileManager.default.temporaryDirectory
        XCTAssertTrue(AppModel.isManualPDF(folder.appendingPathComponent("Camera manual.pdf")))
        XCTAssertTrue(AppModel.isManualPDF(folder.appendingPathComponent("MANUAL.PDF")))
        XCTAssertFalse(AppModel.isManualPDF(folder.appendingPathComponent("P1010001.JPG")))
        XCTAssertFalse(AppModel.isManualPDF(folder.appendingPathComponent("manual")))
        XCTAssertFalse(AppModel.isManualPDF(try XCTUnwrap(URL(string: "x-test-scheme:/manual.pdf"))), "not a file")
    }

    func testSampleVariantNeedsSampleMode() {
        // Outside screenshot mode the launch argument does nothing.
        if !SampleMode.isActive { XCTAssertNil(LearnTabRoot.sampleVariant) }
    }
}
