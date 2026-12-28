import XCTest
@testable import CameraTransfer

/// Pass 3: the owner's Import done screenshot ("Unhelpful text, sloppy interface") and its rules.
final class DoneScreenWordingTests: XCTestCase {
    // MARK: Names in sentences

    func testANameIsSetApartFromTheSentence() {
        XCTAssertEqual(NameInText.quoted("2025 Move to Lightroom later if upgrade storage"),
                       "\u{201C}2025 Move to Lightroom later if upgrade storage\u{201D}")
        XCTAssertEqual(NameInText.quoted("OM SYSTEM"), "\u{201C}OM SYSTEM\u{201D}")
        XCTAssertEqual(NameInText.quoted("the card"), "the card", "a generic stand-in is not a name")
        XCTAssertEqual(NameInText.quoted("\u{201C}Already\u{201D}"), "\u{201C}Already\u{201D}", "never quoted twice")
        XCTAssertEqual(NameInText.quoted(""), "")
    }

    func testWhereThePhotosAreNamesTheAlbumApart() {
        XCTAssertEqual(ImportDoneWording.destination(added: 545, album: "2025 Move to Lightroom later if upgrade storage", toPhotos: true),
                       "They are in Photos, in the album \u{201C}2025 Move to Lightroom later if upgrade storage\u{201D}.")
        XCTAssertEqual(ImportDoneWording.destination(added: 1, album: nil, toPhotos: true), "It is in Photos.")
        XCTAssertNil(ImportDoneWording.destination(added: 3, album: nil, toPhotos: false))
        XCTAssertNil(ImportDoneWording.destination(added: 0, album: "A", toPhotos: true))
    }

    func testTheCardLinesNameTheCardApart() throws {
        var input = ImportStatusInput(cardName: "OM SYSTEM")
        input.stage = .ended
        input.total = 10
        input.added = 4
        input.newlyAdded = 4
        input.failed = 6
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertTrue(block.sentences.contains { $0.contains("on \u{201C}OM SYSTEM\u{201D}") }, "\(block.sentences)")
    }

    // MARK: The done summary

    func testTheSummaryLineRepeatsNothingAndFoldsInTheTime() {
        XCTAssertEqual(ImportDoneWording.summaryParts(pairs: 544, files: 1_089, took: "Took 4 min"),
                       ["544 RAW + JPEG pairs", "1,089 files", "took 4 min"])
        XCTAssertEqual(ImportDoneWording.summaryParts(pairs: 1, files: 1, took: nil), ["1 RAW + JPEG pair", "1 file"])
        for part in ImportDoneWording.summaryParts(pairs: 544, files: 1_089, took: "Took 1 h 5 min") {
            XCTAssertFalse(part.contains("video"), "the headline already counts videos")
        }
    }

    func testTheDoneHeadlineIsSaidOnce() throws {
        var input = ImportStatusInput(cardName: "OM SYSTEM")
        input.stage = .ended
        input.total = 545
        input.added = 545
        input.newlyAdded = 545
        input.newlyAddedVideos = 1
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertEqual(block.title, "544 photos and 1 video added")
        XCTAssertEqual(block.button, .done)
        XCTAssertFalse(CardRemovalWording.copiedShort.contains("Check the card"))
        XCTAssertFalse(CardRemovalWording.copiedLine.contains("Check the card before"), "it said how: run the check")
    }

    // MARK: Activity pill

    func testThePillNeverCoversAScreensMainButton() {
        for undo in [false, true] {
            for compact in [false, true] {
                let mode = ShellAccessoryPolicy.mode(immersive: false, hasUndo: undo, hasActivity: true,
                                                     screenHasMainButton: true, compactHeight: compact)
                XCTAssertNotEqual(mode, .pill, "undo \(undo), compact \(compact)")
            }
        }
    }

    func testEveryPillTitleNamesWhatItCounts() {
        XCTAssertEqual(StatusWording.progress(verb: "Identifying wildlife", done: 105, total: 267), "Identifying wildlife \u{00B7} 105 of 267")
        XCTAssertEqual(StatusWording.progress(verb: JobWords.analysis.running, done: 1_985, total: 2_000), "Analyzing photos \u{00B7} 1,985 of 2,000")
        XCTAssertEqual(StatusWording.progress(verb: "Importing photos", done: 0, total: 0), "Importing photos")
        // The Watch reads the count from the title.
        XCTAssertEqual(WatchSnapshotBuilder.counts(inTitle: "Identifying wildlife \u{00B7} 105 of 267")?.done, 105)
        XCTAssertEqual(CullPhotosScope.recent(count: 2000).title, "Latest 2,000 photos")
    }

    func testTheCardLineDoesNotRepeatTheButtonBesideIt() {
        XCTAssertEqual(CardRemovalWording.besideCheckButton(CardRemovalWording.notImportedLine(55)),
                       "Everything in this import is copied. 55 other files on the card were not imported.")
        XCTAssertEqual(CardRemovalWording.besideCheckButton(CardRemovalWording.keepLine(3)), CardRemovalWording.keepLine(3))
    }
}
