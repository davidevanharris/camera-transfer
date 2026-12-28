import XCTest
@testable import CameraTransfer

/// Interface wording over the whole input space: singular and plural right, numbers with separators,
/// whole sentences end with a full stop, no double spaces.
@MainActor
final class WordingNightTests: XCTestCase {
    private let counts = [0, 1, 2, 1000, 12_345]

    private func assertClean(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(text.contains("  "), "double space: \(text)", file: file, line: line)
        XCTAssertFalse(text.contains(".."), "double full stop: \(text)", file: file, line: line)
        // A lone 1 (not the end of "1,001") before a plural noun or verb.
        let singularBad = try! NSRegularExpression(pattern: "(^|[^0-9,])1 (photos|files|items|videos|pairs|frames|Copies|shots|rejects|keepers|are|stay)\\b")
        XCTAssertNil(singularBad.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), "singular count with a plural word: \(text)", file: file, line: line)
        for bad in ["1000 ", "12345"] {
            XCTAssertFalse(text.contains(bad), "\"\(bad)\" in: \(text)", file: file, line: line)
        }
    }

    // MARK: End Import

    func testEndImportMessageIsSingularForOneAndNeverSaysZeroPhotosStay() {
        XCTAssertEqual(ImportEndWording.message(added: 1, left: 1, cardName: "Card A"),
                       "1 photo stays in Photos. The other 1 stays on \u{201C}Card A\u{201D} and is not imported.")
        XCTAssertEqual(ImportEndWording.message(added: 0, left: 5, cardName: "Card A"),
                       "Nothing from this import is in Photos yet. All 5 stay on \u{201C}Card A\u{201D} and are not imported.")
        XCTAssertEqual(ImportEndWording.message(added: 0, left: 1, cardName: "Card A"),
                       "Nothing from this import is in Photos yet. The 1 photo left stays on \u{201C}Card A\u{201D} and is not imported.")
        XCTAssertEqual(ImportEndWording.message(added: 3, left: 0, cardName: "Card A"), "3 photos stay in Photos.")
        for added in counts {
            for left in counts {
                let text = ImportEndWording.message(added: added, left: left, cardName: "Card A")
                assertClean(text)
                XCTAssertTrue(text.hasSuffix("."), text)
            }
        }
    }

    // MARK: Unfinished import

    func testDiscardButtonSaysOneCopyForOneFile() {
        func state(staged: Int) -> ImportSessionState {
            let names = (0..<max(staged, 1)).map { "F\($0).JPG" }
            let header = ImportSessionState.Header(sessionID: "s", sourceID: "card", sourceName: "Card", options: ImportOptions(),
                                                   units: names.map { [$0] }, unitNames: names, startedAt: Date())
            var state = ImportSessionState(header: header)
            for (index, name) in names.prefix(staged).enumerated() {
                state.apply(.init(unitID: name, status: .staged(StagedUnitRecord(files: [
                    StagedFileRecord(item: ImporterTests.item(name), stagedPath: "\(index)/\(name)", sha256: nil)]))))
            }
            return state
        }
        XCTAssertEqual(ImportSessionWording.discardButtonTitle(state(staged: 0)), "Discard Unfinished Import")
        XCTAssertEqual(ImportSessionWording.discardButtonTitle(state(staged: 1)), "Delete 1 Copy and Discard")
        XCTAssertEqual(ImportSessionWording.discardButtonTitle(state(staged: 2)), "Delete 2 Copies and Discard")
        let one = ImportSessionWording.interruptedMessage(state(staged: 1))
        XCTAssertTrue(one.contains("1 of its items is already copied to this device and goes to Photos"), one)
        assertClean(one)
    }

    // MARK: Counts with separators

    func testCountsAboveNineHundredNinetyNineHaveSeparators() {
        XCTAssertEqual(StatusWording.progress(verb: "Importing photos", done: 1234, total: 5678), "Importing photos \u{00B7} 1,234 of 5,678")
        XCTAssertEqual(ActivityControls.pausedTitle(left: 2200), "Paused \u{00B7} 2,200 left to import")
        XCTAssertEqual(PhotosWording.items(1200), "1,200 items")
        XCTAssertEqual(PhotosWording.photos(1), "1 photo")
        var summary = ImportRunSummary()
        summary.imported = 1234
        summary.importedFiles = 1234
        summary.skippedAlreadyImported = 2000
        XCTAssertTrue(summary.line.hasPrefix("1,234 imported, 2,000 already imported"), summary.line)
        XCTAssertEqual(CullImportWording.importButton(count: 1500), "Import 1,500 Photos")
        XCTAssertEqual(BestPhotosPlan.question(photos: 1, measuredSecondsPerPhoto: 0.1, device: "iPhone").title, "Analyze 1 photo?")
    }

    func testCullImportReportWordingOverCounts() {
        for imported in counts {
            for rejected in counts {
                var left = CullNotImported()
                left.rejected = rejected
                left.notReviewed = imported
                let report = CullImportWording.afterImport(imported: imported, alreadyInPhotos: rejected, left: left, cancelled: false)
                for text in [report.headline, report.detail, report.cardNote, CullImportWording.beforeImport(left)] {
                    assertClean(text)
                }
            }
        }
    }

    // MARK: Rejects review

    func testSharpestOfATwoFrameBurstSaysTheOtherFrame() {
        let candidate = CullRejectsReview.Candidate(id: CullContentID(rawValue: "a"), captureDate: nil, suggestion: nil,
                                                    relativeSharpness: nil, sharpnessRank: 1, burstCount: 2)
        XCTAssertEqual(CullRejectsReview.score(candidate).detail, "Measured against the other frame.")
        var many = candidate
        many.burstCount = 1001
        XCTAssertEqual(CullRejectsReview.score(many).detail, "Measured against the other 1,000 frames.")
    }

    // MARK: Library Analysis

    func testNotStartedIsSaidOnceNotTwice() {
        let progress = LAProgress()
        let headline = LibraryAnalysisWording.progressLine(progress)
        let status = LibraryAnalysisWording.status(state: LARunState(), progress: progress, isRunning: false, access: .full)
        XCTAssertEqual(headline, "Not started")
        XCTAssertFalse(status.hasPrefix(headline), "the line under \"Not started\" repeats it: \(status)")
        XCTAssertEqual(LibraryAnalysisWording.favorited(1200), "Added 1,200 photos to Favorites.")
    }

    func testLibraryAnalysisLockScreenTitlesFit() {
        for state in [JobState.running, .paused, .stopped, .finished, .failed] {
            let title = JobStatusRules.title(.libraryAnalysis, state)
            XCTAssertLessThanOrEqual(title.count, 22, title)
        }
    }

    // MARK: Status words

    func testNeedsYouIsWrittenTheSameEverywhere() {
        XCTAssertEqual(StatusWording.collapsed([.needsYou]), "Needs You")
        XCTAssertEqual(JobWords.generic(running: "Working").failed, "Needs You")
        XCTAssertEqual(ImportActivityAttributes.RunState.needsYou.label, "Needs You")
    }

    // MARK: Errors

    func testSizeMismatchSaysWhatHappenedWithReadableNumbers() {
        let text = ImportSourceError.sizeMismatch(expected: 24_117_248, actual: 1_000).errorDescription ?? ""
        XCTAssertEqual(text, "The copy came out a different size from the original (1,000 bytes, not 24,117,248), so it was not kept. The original was not changed.")
    }

    // MARK: Second pass

    func testCullProgressSaysWhySinglePhotosAreNotCounted() {
        XCTAssertEqual(CullProgressWording.singlesLine(analyzed: 30, allPhotos: 33, locale: Locale(identifier: "en_US")),
                       "3 single photos are not in a burst, so they are not analyzed.")
        XCTAssertEqual(CullProgressWording.singlesLine(analyzed: 30, allPhotos: 31), "1 single photo is not in a burst, so it is not analyzed.")
        XCTAssertNil(CullProgressWording.singlesLine(analyzed: 30, allPhotos: 30))
        XCTAssertNil(CullProgressWording.singlesLine(analyzed: 0, allPhotos: 5))
        XCTAssertEqual(CullProgressWording.singlesLine(analyzed: 10, allPhotos: 1_210, locale: Locale(identifier: "en_US")),
                       "1,200 single photos are not in a burst, so they are not analyzed.")
    }

    private func historyEntry(_ outcome: ImportHistoryEntry.Outcome, imported: Int, remaining: Int,
                              reason: ImportStopReason? = nil) -> ImportHistoryEntry {
        var entry = ImportHistoryEntry(id: "w", sourceName: "SD_CARD", startedAt: Date(timeIntervalSince1970: 0),
                                       endedAt: Date(timeIntervalSince1970: 60), outcome: outcome, destination: "Photos library",
                                       imported: imported, alreadyImported: 0, notImported: 0, remaining: remaining,
                                       cause: nil, problems: [])
        entry.stopReason = reason
        return entry
    }

    func testHistoryHeadlineDoesNotRepeatTheStatusWord() {
        let paused = historyEntry(.stopped, imported: 40, remaining: 20, reason: .systemPaused)
        XCTAssertEqual(StatusWording.kind(for: paused).word, "Paused")
        XCTAssertEqual(paused.headlineUnderStatus, "Imported 40 items")
        XCTAssertEqual(paused.headline, "Paused after 40 items", "the headline without a status word beside it keeps its own")
        XCTAssertEqual(historyEntry(.stopped, imported: 1_200, remaining: 5).headlineUnderStatus, "Imported 1,200 items")
        XCTAssertEqual(historyEntry(.interrupted, imported: 0, remaining: 9).headlineUnderStatus,
                       "The app closed before any photo was imported")
        XCTAssertEqual(historyEntry(.interrupted, imported: 3, remaining: 9).headlineUnderStatus, "Imported 3 items before the app closed")
        for entry in [paused, historyEntry(.interrupted, imported: 3, remaining: 9)] {
            let word = StatusWording.kind(for: entry).word
            XCTAssertFalse(entry.headlineUnderStatus.hasPrefix(word), entry.headlineUnderStatus)
        }
    }

    func testCardFinishSheetNamesKeptPhotosAsItsButtonsDo() {
        for kind in [CullSourceKind.folder, .library] {
            let lead = CullFinishWording.lead(kind)
            XCTAssertTrue(lead.contains("kept photos"), lead)
            XCTAssertFalse(lead.lowercased().contains("keepers"), lead)
        }
        XCTAssertTrue(CullFinishWording.importTitle(kept: 6).contains("Kept Photos"))
    }
}
