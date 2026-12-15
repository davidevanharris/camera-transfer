import XCTest
@testable import CameraTransfer

/// Import spec v2: status model, status block wording, time left, start sheet, remembered options,
/// Pause and End Import marks, the Import root. All data is synthetic.
final class ImportFlowTests: XCTestCase {
    // MARK: Status model

    func testStatusColoursFollowTheRules() {
        XCTAssertEqual(ImportOperationStatus.needsYou.tint, .amber)
        XCTAssertEqual(ImportOperationStatus.partlyDone.tint, .amber)
        XCTAssertEqual(ImportOperationStatus.couldnt.tint, .red)
        XCTAssertEqual(ImportOperationStatus.done.tint, .green)
        for grey in [ImportOperationStatus.paused, .stopped, .nothingNew] { XCTAssertEqual(grey.tint, .grey) }
        for status in ImportOperationStatus.allCases where status != .preparing && status != .running {
            XCTAssertNotNil(status.symbol, "\(status) has an icon, never colour alone")
        }
        XCTAssertEqual(ImportOperationStatus.couldnt.symbol, "xmark.circle.fill")
        XCTAssertEqual(ImportOperationStatus.needsYou.symbol, "exclamationmark.circle.fill")
    }

    // MARK: Time left (spec 2.16)

    func testTimeLeftRules() {
        XCTAssertEqual(ImportTimeLeft.line(seconds: 340, elapsed: 10, done: 50), "Estimating\u{2026}", "first 15 s")
        XCTAssertEqual(ImportTimeLeft.line(seconds: 340, elapsed: 60, done: 5), "Estimating\u{2026}", "fewer than 10 photos")
        XCTAssertEqual(ImportTimeLeft.line(seconds: nil, elapsed: 60, done: 50), "Estimating\u{2026}")
        XCTAssertEqual(ImportTimeLeft.line(seconds: 30, elapsed: 60, done: 50), "Less than 1 min left")
        XCTAssertEqual(ImportTimeLeft.line(seconds: 340, elapsed: 60, done: 50), "About 6 min left", "rounded up")
        XCTAssertEqual(ImportTimeLeft.line(seconds: 1260, elapsed: 60, done: 50), "About 25 min left", "5 min steps from 20 min")
        XCTAssertEqual(ImportTimeLeft.line(seconds: 3600, elapsed: 60, done: 50), "About 1 hr left")
        XCTAssertEqual(ImportTimeLeft.line(seconds: 4801, elapsed: 60, done: 50), "About 1 hr 30 min left", "10 min steps over 1 hr")
        XCTAssertEqual(ImportTimeLeft.took(seconds: 660), "Took 11 min")
        XCTAssertEqual(ImportTimeLeft.took(seconds: 3900), "Took 1 hr 5 min")
        XCTAssertEqual(ImportTimeLeft.took(seconds: 10), "Took 1 min")
    }

    // MARK: Status block (spec 2.5 to 2.9)

    private func input(_ stage: ImportStatusInput.Stage, added: Int = 298, total: Int = 732) -> ImportStatusInput {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = stage
        input.total = total
        input.added = added
        return input
    }

    func testIdleHasNoBlock() {
        XCTAssertNil(ImportStatusWording.block(ImportStatusInput(cardName: "Card A")))
    }

    func testRunningStepOneCountsPhotosCopiedFromTheCard() throws {
        var running = input(.running)
        running.copied = 412
        running.timeLine = "About 6 min left"
        let block = try XCTUnwrap(ImportStatusWording.block(running))
        XCTAssertEqual(block.status, .running)
        XCTAssertEqual(block.word, "Importing")
        XCTAssertEqual(block.step, "Step 1 of 2")
        XCTAssertEqual(block.title, "Reading Card A")
        XCTAssertEqual(block.count, "412 of 732")
        XCTAssertEqual(block.line, "About 6 min left")
        XCTAssertNil(block.cardDoneLine)
        XCTAssertEqual(block.button, .pause)
        XCTAssertTrue(block.button?.isSecondary == true, "Pause is secondary weight")
        XCTAssertEqual(block.accessibilityLabel, "Importing, Step 1 of 2, Reading Card A, 412 of 732, About 6 min left")
    }

    func testRunningStepTwoCountsPhotosAddedToPhotos() throws {
        var running = input(.running, added: 590)
        running.copied = 732
        running.cardFinished = true
        let block = try XCTUnwrap(ImportStatusWording.block(running))
        XCTAssertEqual(block.step, "Step 2 of 2")
        XCTAssertEqual(block.title, "Finishing in Photos")
        XCTAssertEqual(block.count, "590 of 732")
        XCTAssertEqual(block.cardDoneLine, "All originals copied. You can remove the card.")
        XCTAssertEqual(block.line, "Estimating\u{2026}")
    }

    func testPausedByYou() throws {
        var paused = input(.ended)
        paused.pauseCause = .you
        let block = try XCTUnwrap(ImportStatusWording.block(paused))
        XCTAssertEqual(block.status, .paused)
        XCTAssertEqual(block.title, "Paused at 298 of 732")
        XCTAssertEqual(block.sentences, ["You paused this import.",
                                         "298 photos are in Photos. The other 434 are still on Card A.",
                                         "Tap Resume to import the remaining 434."])
        XCTAssertEqual(block.button, .resume)
    }

    func testPausedByIOSAndAppClosed() throws {
        var ios = input(.ended)
        ios.pauseCause = .iOS
        XCTAssertEqual(ImportStatusWording.block(ios)?.sentences.first, "iOS paused this import when the iPhone locked.")
        let closed = input(.unfinished)
        XCTAssertEqual(ImportStatusWording.block(closed)?.sentences.first, "The app was closed during this import.")
        var away = input(.unfinished)
        away.cardConnected = false
        XCTAssertEqual(ImportStatusWording.block(away)?.sentences.last, "Connect Card A, then tap Resume to import the remaining 434.")
    }

    func testStoppedAfterEndImport() throws {
        var stopped = input(.ended)
        stopped.pauseCause = .you
        stopped.ended = true
        let block = try XCTUnwrap(ImportStatusWording.block(stopped))
        XCTAssertEqual(block.status, .stopped)
        XCTAssertEqual(block.title, "Import ended at 298 of 732")
        XCTAssertEqual(block.sentences, ["You ended this import.",
                                         "298 photos are in Photos. The other 434 are still on Card A and were not imported.",
                                         "To bring them in, tap Import 434 Photos."])
        XCTAssertEqual(block.button, .importRemaining(434))
        XCTAssertEqual(block.button?.label, "Import 434 Photos")
    }

    func testReconnectTheCard() throws {
        var gone = input(.ended)
        gone.pauseCause = .disconnected
        gone.cardConnected = false
        let block = try XCTUnwrap(ImportStatusWording.block(gone))
        XCTAssertEqual(block.status, .needsYou)
        XCTAssertEqual(block.title, "Reconnect Card A")
        XCTAssertEqual(block.sentences, ["Card A was disconnected at 298 of 732.", "298 photos are in Photos.",
                                         "Reconnect the card to import the remaining 434."])
        XCTAssertEqual(block.button, .resumeLater)
    }

    func testNotEnoughStorageSaysHowMuchToFree() throws {
        var full = input(.ended)
        full.pauseCause = .storage(needed: 25_500_000_000, free: 4_200_000_000)
        let block = try XCTUnwrap(ImportStatusWording.block(full))
        XCTAssertEqual(block.title, "Not enough storage")
        XCTAssertEqual(block.sentences.first, "The import stopped at 298 of 732.")
        XCTAssertTrue(block.sentences.last?.hasPrefix("Free up at least ") == true, block.sentences.last ?? "")
        XCTAssertTrue(block.sentences.last?.hasSuffix(" on this iPhone, then tap Resume.") == true)
        full.pauseCause = .storage(needed: nil, free: nil)
        XCTAssertEqual(ImportStatusWording.block(full)?.sentences.last, "Free up space on this iPhone, then tap Resume.")
    }

    func testCouldntReadIsRedWithTryAgain() throws {
        var unreadable = ImportStatusInput(cardName: "Card A")
        unreadable.listFailure = "The card did not answer."
        let block = try XCTUnwrap(ImportStatusWording.block(unreadable))
        XCTAssertEqual(block.status, .couldnt)
        XCTAssertEqual(block.word, "Couldn\u{2019}t Read Card A")
        XCTAssertEqual(block.title, "The card stopped responding")
        XCTAssertEqual(block.sentences.count, 3)
        XCTAssertEqual(block.button?.label, "Try Again")
    }

    func testPartlyDone() throws {
        var partly = input(.ended, added: 720)
        partly.newlyAdded = 720
        partly.failed = 12
        let block = try XCTUnwrap(ImportStatusWording.block(partly))
        XCTAssertEqual(block.status, .partlyDone)
        XCTAssertEqual(block.title, "720 of 732 photos added")
        XCTAssertEqual(block.sentences, ["12 photos could not be added to Photos.",
                                         "Their originals are still on Card A. Keep the card.",
                                         "Tap Try 12 Photos Again."])
        XCTAssertEqual(block.button?.label, "Try 12 Photos Again")
    }

    func testDoneOnlyWhenSomethingWasAdded() throws {
        var done = input(.ended, added: 732)
        done.newlyAdded = 732
        done.tookSeconds = 660
        let block = try XCTUnwrap(ImportStatusWording.block(done))
        XCTAssertEqual(block.status, .done)
        XCTAssertEqual(block.title, "732 photos added")
        XCTAssertEqual(block.line, "Took 11 min")
        XCTAssertEqual(block.button?.label, "Cull 732 Photos")

        var nothing = input(.ended, added: 10, total: 10)
        nothing.newlyAdded = 0
        nothing.alreadyInPhotos = 10
        let none = try XCTUnwrap(ImportStatusWording.block(nothing))
        XCTAssertEqual(none.status, .nothingNew, "a run that added nothing is never Done")
        XCTAssertEqual(none.title, "Nothing new on Card A")
        XCTAssertEqual(none.sentences, ["Nothing was added to Photos."])
        XCTAssertEqual(none.button, .done)
    }

    func testPhotosTheCardDidNotShowNeedYou() throws {
        var missing = input(.ended)
        missing.pauseCause = .notListed
        let block = try XCTUnwrap(ImportStatusWording.block(missing))
        XCTAssertEqual(block.status, .needsYou)
        XCTAssertEqual(block.title, "434 photos not found on Card A")
        XCTAssertEqual(block.button, .readAgain)
    }

    func testCheckingBeforeContinuing() throws {
        let block = try XCTUnwrap(ImportStatusWording.block(input(.checking)))
        XCTAssertEqual(block.status, .preparing)
        XCTAssertEqual(block.title, "Checking Card A\u{2026}")
        XCTAssertEqual(block.line, "Comparing the card with the 298 photos in Photos")
        XCTAssertEqual(block.button, .pause)
    }

    func testPauseCauseMapping() {
        XCTAssertEqual(ImportStatusWording.pauseCause(.userStopped), .you)
        XCTAssertEqual(ImportStatusWording.pauseCause(.systemPaused), .iOS)
        XCTAssertEqual(ImportStatusWording.pauseCause(.appEnded), .appClosed)
        XCTAssertEqual(ImportStatusWording.pauseCause(.sourceDisconnected), .disconnected)
        XCTAssertEqual(ImportStatusWording.pauseCause(.photosAccess), .photosAccess)
        XCTAssertNil(ImportStatusWording.pauseCause(nil))
    }

    func testEndImportConfirmation() {
        XCTAssertEqual(ImportEndWording.title, "End this import?")
        XCTAssertEqual(ImportEndWording.message(added: 298, left: 434, cardName: "Card A"),
                       "298 photos stay in Photos. The other 434 stay on Card A and are not imported.")
    }

    // MARK: Counting words

    func testCountingWords() {
        XCTAssertEqual(ImportCountWording.photosAndVideos(photos: 732, videos: 12), "732 photos and 12 videos")
        XCTAssertEqual(ImportCountWording.photosAndVideos(photos: 1, videos: 0), "1 photo")
        XCTAssertEqual(ImportCountWording.importButton(photos: 732, videos: 0), "Import 732 Photos")
        XCTAssertEqual(ImportCountWording.importButton(photos: 732, videos: 12), "Import 732 Photos and 12 Videos")
        XCTAssertEqual(ImportCountWording.importButton(photos: 0, videos: 1), "Import 1 Video")
        XCTAssertEqual(ImportCountWording.files(828), "828 files")
    }

    // MARK: Start sheet

    func testStartFactsAndButton() {
        let all = ImportStartFacts.make(unitSizes: [(10, false), (10, false), (10, true)], needed: 40, available: nil)
        XCTAssertEqual(all.buttonLabel, "Import 2 Photos and 1 Video")
        XCTAssertFalse(all.spaceIsShort)
        let short = ImportStartFacts.make(unitSizes: [(10, false), (10, false), (10, false)], needed: 40, available: 25)
        XCTAssertEqual(short.photosThatFit, 1, "working space counted once, then units in order")
        XCTAssertEqual(short.buttonLabel, "Import 1 Photo That Fits")
        let none = ImportStartFacts.make(unitSizes: [(10, false)], needed: 20, available: 5)
        XCTAssertNil(none.buttonLabel, "no button when nothing fits")
    }

    func testOptionsSummaryAndRows() {
        var options = ImportOptions()
        XCTAssertEqual(ImportOptionsWording.summary(options, newOnly: true),
                       "New Photos Only \u{00B7} RAW + JPEG together \u{00B7} Videos included \u{00B7} Originals stay on card")
        ImportOptionsWording.setVideos(false, in: &options)
        XCTAssertEqual(options.what, .photosOnly)
        ImportOptionsWording.apply(.separate, to: &options)
        XCTAssertEqual(options.rawJPEG, .separate)
        XCTAssertEqual(options.what, .photosOnly, "the videos choice is kept")
        ImportOptionsWording.apply(.jpegOnly, to: &options)
        XCTAssertEqual(ImportRawChoice(options), .jpegOnly)
        XCTAssertFalse(ImportOptionsWording.includesVideos(options))
        options.deleteAfterImport = true
        XCTAssertTrue(ImportOptionsWording.summary(options, newOnly: false).hasPrefix("All Photos \u{00B7} JPEG Only"))
        XCTAssertTrue(ImportOptionsWording.summary(options, newOnly: false).hasSuffix("Originals deleted after verifying"))
    }

    func testCarriedOverChoiceIsCalledOut() {
        var options = ImportOptions()
        options.what = .jpegOnly
        XCTAssertEqual(ImportOptionsWording.carriedOverWarning(options, remembered: true, rawFiles: 96, jpegFiles: 732, videos: 0),
                       "JPEG Only was used last time. The 96 RAW files on this card will not be imported.")
        XCTAssertNil(ImportOptionsWording.carriedOverWarning(options, remembered: false, rawFiles: 96, jpegFiles: 732, videos: 0))
        XCTAssertNil(ImportOptionsWording.carriedOverWarning(ImportOptions(), remembered: true, rawFiles: 96, jpegFiles: 732, videos: 4))
    }

    func testRememberedChoicesNeverIncludeDeleting() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ImportFlowTests-\(UUID().uuidString)"))
        let store = ImportChoicesStore(defaults: defaults)
        var options = ImportOptions()
        options.what = .jpegOnly
        options.deleteAfterImport = true
        options.rememberDelete = true
        let choices = RememberedImportChoices(options: options, newOnly: true, albumEnabled: true, albumID: "a1", albumTitle: "Marsh Birds")
        store.remember(choices, cardKey: "uuid:CARD-A", cameraModel: "GR IV")
        let byCard = try XCTUnwrap(store.choices(cardKey: "uuid:CARD-A", cameraModel: nil))
        XCTAssertFalse(byCard.options.deleteAfterImport, "deleting originals is never remembered")
        XCTAssertFalse(byCard.options.rememberDelete)
        XCTAssertEqual(byCard.options.what, .jpegOnly)
        XCTAssertEqual(byCard.albumTitle, "Marsh Birds")
        XCTAssertNotNil(store.choices(cardKey: "uuid:OTHER", cameraModel: "GR IV"), "falls back to the camera model")
        XCTAssertNil(store.choices(cardKey: "uuid:OTHER", cameraModel: "OM-5"))

        XCTAssertEqual(ImportOptionsWording.provenance(current: choices, remembered: nil), .default)
        XCTAssertEqual(ImportOptionsWording.provenance(current: choices, remembered: byCard), .lastUsed,
                       "a delete turned on for one import does not count as a change")
        var changed = choices
        changed.newOnly = false
        XCTAssertEqual(ImportOptionsWording.provenance(current: changed, remembered: byCard), .changed)
        XCTAssertEqual(ImportOptionsWording.Provenance.lastUsed.label, "Last Used")
    }

    // MARK: Pause and End marks

    func testMarksPersistAndPrune() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ImportFlowTests-\(UUID().uuidString)"))
        let marks = ImportSessionMarks(defaults: defaults)
        marks.set(.paused, for: "a")
        marks.set(.ended, for: "b")
        XCTAssertEqual(ImportSessionMarks(defaults: defaults).mark(for: "a"), .paused, "kept across launches")
        XCTAssertEqual(marks.mark(for: "b"), .ended)
        marks.set(nil, for: "a")
        XCTAssertNil(marks.mark(for: "a"))
        marks.prune(keeping: [])
        XCTAssertNil(marks.mark(for: "b"))
    }

    @MainActor
    func testPauseMarksTheUnfinishedImportAndResumeClearsIt() throws {
        let model = ImporterModel()
        let header = ImportSessionState.Header(sessionID: "flow-\(UUID().uuidString)", sourceID: "card", sourceName: "Card A",
                                               options: ImportOptions(), units: [["A.JPG"]], unitNames: ["A"], startedAt: Date())
        model.pendingResume = ImportSessionState(header: header)
        model.pause()
        XCTAssertEqual(model.marks.mark(for: header.sessionID), .paused)
        XCTAssertFalse(model.isImporting)
        model.resume()
        XCTAssertNil(model.marks.mark(for: header.sessionID), "Resume is the person's choice: the mark goes")
        model.setMark(nil, for: header.sessionID)
    }

    // MARK: Import root

    func testRootButtonPriority() {
        XCTAssertEqual(ImportRootAction.choose(isImporting: false, resumable: ("Action Card", "s"), newPhotos: 212)?.label,
                       "Resume Action Card")
        XCTAssertEqual(ImportRootAction.choose(isImporting: false, resumable: nil, newPhotos: 212)?.label, "Import 212 Photos")
        XCTAssertNil(ImportRootAction.choose(isImporting: false, resumable: nil, newPhotos: 0))
        XCTAssertNil(ImportRootAction.choose(isImporting: true, resumable: ("Action Card", "s"), newPhotos: 212))
    }

    func testRecentImportsAreTodayAndYesterday() {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        func entry(_ id: String, daysAgo: Int, imported: Int, outcome: ImportHistoryEntry.Outcome) -> ImportHistoryEntry {
            let end = now.addingTimeInterval(TimeInterval(-daysAgo * 86_400))
            return ImportHistoryEntry(id: id, sourceName: id, startedAt: end, endedAt: end, outcome: outcome, destination: "Photos",
                                      imported: imported, alreadyImported: 0, notImported: 0, remaining: 0, cause: nil, problems: [])
        }
        let history = [entry("A", daysAgo: 0, imported: 732, outcome: .finished),
                       entry("B", daysAgo: 0, imported: 404, outcome: .finished),
                       entry("C", daysAgo: 1, imported: 5, outcome: .finishedWithProblems),
                       entry("D", daysAgo: 3, imported: 9, outcome: .finished)]
        XCTAssertEqual(ImportRecentWording.recent(history, now: now, calendar: calendar).map(\.id).sorted(), ["A", "B", "C"])
        XCTAssertEqual(ImportRecentWording.todayHeadline(history, now: now, calendar: calendar), "1,136 items added")
        XCTAssertEqual(ImportRecentWording.status(history[0]), .done)
        XCTAssertEqual(ImportRecentWording.status(history[2]), .partlyDone)
        XCTAssertEqual(ImportRecentWording.status(entry("E", daysAgo: 0, imported: 0, outcome: .finished)), .nothingNew)
    }

    // MARK: Batch 2: notifications, finish, recap

    private func content(_ input: ImportStatusInput) -> ImportNotificationContent? {
        guard let block = ImportStatusWording.block(input) else { return nil }
        return ImportNotificationWording.content(card: input.cardName, block: block, input: input)
    }

    func testNotificationsSayOnlyCardStatusAndAction() throws {
        var done = input(.ended, added: 732)
        done.newlyAdded = 732
        XCTAssertEqual(content(done), ImportNotificationContent(
            title: "Card A: Done", body: "732 photos added to Photos. All originals copied: you can remove the card."))

        var gone = input(.ended, added: 120, total: 404)
        gone.cardName = "Card B"
        gone.pauseCause = .disconnected
        gone.cardConnected = false
        XCTAssertEqual(content(gone), ImportNotificationContent(
            title: "Card B: Needs You",
            body: "Card B was disconnected at 120 of 404. 120 photos are in Photos. Reconnect the card to import the remaining 284."))

        var ios = input(.ended)
        ios.pauseCause = .iOS
        XCTAssertEqual(content(ios)?.body, "iOS paused the import at 298 of 732. Open the app to resume.")

        var partly = input(.ended, added: 720)
        partly.newlyAdded = 720
        partly.failed = 12
        XCTAssertEqual(content(partly)?.body, "720 of 732 photos added. 12 are still on the card. Open the app to try them again.")
    }

    func testNoNotificationForNothingNewStoppedOrYourOwnPause() {
        var nothing = input(.ended, added: 10, total: 10)
        nothing.newlyAdded = 0
        XCTAssertNil(content(nothing), "Nothing New: no notification")
        var mine = input(.ended)
        mine.pauseCause = .you
        XCTAssertNil(content(mine))
        var ended = input(.ended)
        ended.ended = true
        XCTAssertNil(content(ended))
        XCTAssertNil(content(input(.running)))
    }

    func testFinishButtonCanResumeAnotherCard() {
        XCTAssertEqual(ImportSlotAction.resumeOther(card: "Action Card", sessionID: "s").label, "Resume Action Card")
        XCTAssertFalse(ImportSlotAction.resumeOther(card: "Action Card", sessionID: "s").isSecondary)
        XCTAssertEqual(ImportNextStep.steps(cardIsFolder: true), [.backUpOriginals, .checkBeforeFormatting])
        XCTAssertEqual(ImportNextStep.steps(cardIsFolder: false), [.checkBeforeFormatting])
    }

    func testRecentAssetsAreTodaysNewestOnly() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "ImportFlowTests-\(UUID().uuidString)"))
        let store = ImportRecentAssets(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        store.add(["a", "b"], now: now)
        store.add(["c"], now: now)
        XCTAssertEqual(store.today(now: now), ["c", "b", "a"], "newest first")
        XCTAssertEqual(store.today(now: now.addingTimeInterval(2 * 86_400)), [], "another day starts empty")
        store.add((0..<20).map { "x\($0)" }, now: now)
        XCTAssertEqual(store.today(now: now).count, 12)

        let header = ImportSessionState.Header(sessionID: "s", sourceID: "card", sourceName: "Card A", options: ImportOptions(),
                                               units: [["A.JPG"], ["B.JPG"]], unitNames: ["A", "B"], startedAt: now)
        var state = ImportSessionState(header: header)
        state.apply(.init(unitID: "A.JPG", status: .done(assetIdentifier: "asset-A")))
        let fresh = ImportRecentAssets(defaults: try XCTUnwrap(UserDefaults(suiteName: "ImportFlowTests-\(UUID().uuidString)")))
        fresh.record(state, now: now)
        XCTAssertEqual(fresh.today(now: now), ["asset-A"])
    }

    func testAddedToday() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let entry = ImportHistoryEntry(id: "A", sourceName: "A", startedAt: now, endedAt: now, outcome: .finished, destination: "Photos",
                                       imported: 7, alreadyImported: 0, notImported: 0, remaining: 0, cause: nil, problems: [])
        XCTAssertEqual(ImportRecentWording.addedToday([entry, entry], now: now), 14)
    }

    // MARK: Batch 3: Card Status

    func testCardStatusCountsPhotosPairsVideosAndFiles() {
        let items = [ImporterTests.item("100/A.JPG", size: 8), ImporterTests.item("100/A.ORF", size: 20),
                     ImporterTests.item("100/B.JPG", size: 8), ImporterTests.item("100/C.MOV", size: 100)]
        let facts = CardStatusFacts.make(items: items)
        XCTAssertEqual(facts.photos, 2, "a RAW + JPEG pair is one photo")
        XCTAssertEqual(facts.pairs, 1)
        XCTAssertEqual(facts.videos, 1)
        XCTAssertEqual(facts.files, 4)
        XCTAssertEqual(facts.averagePhotoBytes, 18)
        XCTAssertEqual(CardStatusFacts.roomLeft(free: 1_300 * 18 + 5, averagePhotoBytes: 18), "About 1,300 photos")
        XCTAssertEqual(CardStatusFacts.roomLeft(free: 1_337 * 18, averagePhotoBytes: 18), "About 1,300 photos", "rounded down")
        XCTAssertEqual(CardStatusFacts.roomLeft(free: 5, averagePhotoBytes: 18), "No room for another photo")
        XCTAssertNil(CardStatusFacts.roomLeft(free: 5, averagePhotoBytes: nil))
    }

    func testDoneWithPairsWhoseRAWCheckIsPending() throws {
        var ended = ImportStatusInput(cardName: "Card A")
        ended.stage = .ended
        ended.total = 40
        ended.added = 40
        ended.newlyAdded = 28
        ended.rawCheckPending = 12
        let block = try XCTUnwrap(ImportStatusWording.block(ended))
        XCTAssertEqual(block.word, "Done")
        XCTAssertEqual(block.title, "40 photos added")
        XCTAssertEqual(block.sentences.first, "12 pairs: RAW check pending")
        XCTAssertTrue(block.sentences.last?.contains("Check Before Formatting does not count them as verified") == true)

        var running = ImportStatusInput(cardName: "Card A")
        running.stage = .running
        running.total = 40
        running.rawCheckPending = 1
        XCTAssertEqual(ImportStatusWording.block(running)?.sentences, ["Checking RAWs: 1 pair"])
    }
}
