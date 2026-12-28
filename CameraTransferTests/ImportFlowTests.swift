import XCTest
@testable import CameraTransfer

/// Import spec v2: status model, status block wording, time left, start sheet, remembered options,
/// Pause and End Import marks, the Import root. All data is synthetic.
final class ImportFlowTests: XCTestCase {
    // MARK: Status model (the shell's StatusKind)

    func testImportUsesTheShellStatusLanguage() {
        XCTAssertEqual(StatusStyle.color(.needsYou), StatusStyle.amber)
        XCTAssertEqual(StatusStyle.color(.couldnt), StatusStyle.red)
        XCTAssertEqual(ImportTimeLeft.took(seconds: 660), "Took 11 min")
        XCTAssertEqual(ImportTimeLeft.took(seconds: 3900), "Took 1 h 5 min")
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
        XCTAssertEqual(block.title, "Reading \u{201C}Card A\u{201D}")
        XCTAssertEqual(block.count, "412 of 732")
        XCTAssertEqual(block.line, "About 6 min left")
        XCTAssertNil(block.cardDoneLine)
        XCTAssertEqual(block.button, .pause)
        XCTAssertTrue(block.button?.isSecondary == true, "Pause is secondary weight")
        XCTAssertEqual(block.accessibilityLabel, "Importing, Step 1 of 2, Reading \u{201C}Card A\u{201D}, 412 of 732, About 6 min left")
    }

    func testRunningStepTwoCountsPhotosAddedToPhotos() throws {
        var running = input(.running, added: 590)
        running.copied = 732
        running.cardFinished = true
        let block = try XCTUnwrap(ImportStatusWording.block(running))
        XCTAssertEqual(block.step, "Step 2 of 2")
        XCTAssertEqual(block.title, "Finishing in Photos")
        XCTAssertEqual(block.count, "590 of 732")
        XCTAssertEqual(block.cardDoneLine, CardRemovalWording.unplugLine)
        XCTAssertEqual(block.line, "Estimating\u{2026}")
    }

    func testPausedByYou() throws {
        var paused = input(.ended)
        paused.pauseCause = .you
        let block = try XCTUnwrap(ImportStatusWording.block(paused))
        XCTAssertEqual(block.status, .paused)
        XCTAssertEqual(block.title, "298 of 732 imported")
        XCTAssertEqual(block.sentences, ["You paused this import.",
                                         "298 photos are in Photos. The other 434 are still on \u{201C}Card A\u{201D}.",
                                         "Tap Resume to import the remaining 434."])
        XCTAssertEqual(block.button, .resume)
    }

    func testPausedByIOSAndAppClosed() throws {
        var ios = input(.ended)
        ios.pauseCause = .iOS
        XCTAssertEqual(ImportStatusWording.block(ios)?.sentences.first, "The import paused while the app was in the background.")
        let closed = input(.unfinished)
        XCTAssertEqual(ImportStatusWording.block(closed)?.sentences.first, "The app was closed during this import.")
        var away = input(.unfinished)
        away.cardConnected = false
        XCTAssertEqual(ImportStatusWording.block(away)?.sentences.last, "Connect \u{201C}Card A\u{201D}, then tap Resume to import the remaining 434.")
    }

    func testStoppedAfterEndImport() throws {
        var stopped = input(.ended)
        stopped.pauseCause = .you
        stopped.ended = true
        let block = try XCTUnwrap(ImportStatusWording.block(stopped))
        XCTAssertEqual(block.status, .stopped)
        XCTAssertEqual(block.title, "Import ended at 298 of 732")
        XCTAssertEqual(block.sentences, ["You ended this import.",
                                         "298 photos are in Photos. The other 434 are still on \u{201C}Card A\u{201D} and were not imported.",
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
        XCTAssertEqual(block.title, "Reconnect \u{201C}Card A\u{201D}")
        XCTAssertEqual(block.sentences, ["\u{201C}Card A\u{201D} was disconnected at 298 of 732.", "298 photos are in Photos.",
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
        XCTAssertEqual(block.word, "Couldn\u{2019}t Read \u{201C}Card A\u{201D}")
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
                                         "Their originals are still on \u{201C}Card A\u{201D}. Keep the card.",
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
        XCTAssertEqual(block.button, .done, "Done is the button after an import")
        XCTAssertEqual(block.secondaryButton?.label, "Review 732 Photos")

        var nothing = input(.ended, added: 10, total: 10)
        nothing.newlyAdded = 0
        nothing.alreadyInPhotos = 10
        let none = try XCTUnwrap(ImportStatusWording.block(nothing))
        XCTAssertEqual(none.status, .nothingNew, "a run that added nothing is never Done")
        XCTAssertEqual(none.title, "Nothing new on \u{201C}Card A\u{201D}")
        XCTAssertEqual(none.sentences, ["Nothing was added to Photos."])
        XCTAssertEqual(none.button, .done)
    }

    func testPhotosTheCardDidNotShowNeedYou() throws {
        var missing = input(.ended)
        missing.pauseCause = .notListed
        let block = try XCTUnwrap(ImportStatusWording.block(missing))
        XCTAssertEqual(block.status, .needsYou)
        XCTAssertEqual(block.title, "434 photos not found on \u{201C}Card A\u{201D}")
        XCTAssertEqual(block.button, .readAgain)
    }

    func testCheckingBeforeContinuing() throws {
        let block = try XCTUnwrap(ImportStatusWording.block(input(.checking)))
        XCTAssertEqual(block.status, .preparing)
        XCTAssertEqual(block.title, "Checking \u{201C}Card A\u{201D}\u{2026}")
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
                       "298 photos stay in Photos. The other 434 stay on \u{201C}Card A\u{201D} and are not imported.")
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
        XCTAssertNil(none.buttonLabel, "no Import button when nothing fits")
    }

    /// The bottom bar is never a dead end: when nothing fits, Select Photos… is the main button and
    /// the bar says what is needed and what is free.
    func testStartSlotWhenNothingFitsOffersSelectPhotosAndSaysHowMuch() {
        let bytes: (Int64) -> String = { "\($0) B" }
        let none = ImportStartFacts.make(unitSizes: [(10, false)], needed: 20, available: 5)
        let plan = ImportStartSlotPlan.make(none, device: "iPhone", bytes: bytes)
        XCTAssertEqual(plan?.primary, .selectPhotos)
        XCTAssertEqual(plan?.primaryTitle, "Select Photos\u{2026}")
        XCTAssertEqual(plan?.showsSecondarySelect, false, "not offered twice")
        XCTAssertEqual(plan?.spaceLine, "Not enough space: this import needs 20 B and this iPhone has 5 B free. "
                       + "Free up space on this iPhone, or select fewer photos.")

        let short = ImportStartFacts.make(unitSizes: [(10, false), (10, false), (10, false)], needed: 40, available: 25)
        let some = ImportStartSlotPlan.make(short, device: "iPad", bytes: bytes)
        XCTAssertEqual(some?.primary, .importWhatFits(1))
        XCTAssertEqual(some?.primaryTitle, "Import 1 Photo That Fits")
        XCTAssertEqual(some?.showsSecondarySelect, true)
        XCTAssertEqual(some?.spaceLine, "Not everything fits: this import needs 40 B and this iPad has 25 B free.")

        let all = ImportStartFacts.make(unitSizes: [(10, false)], needed: 20, available: 100)
        let plain = ImportStartSlotPlan.make(all, device: "iPhone", bytes: bytes)
        XCTAssertEqual(plain?.primary, .importAll)
        XCTAssertNil(plain?.spaceLine)
        XCTAssertEqual(plain?.showsSecondarySelect, true)

        XCTAssertNil(ImportStartSlotPlan.make(ImportStartFacts.make(unitSizes: [], needed: 0, available: 5), device: "iPhone"))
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
        XCTAssertEqual(StatusWording.kind(for: history[0]), .done)
        XCTAssertEqual(StatusWording.kind(for: history[2]), .partlyDone)
        XCTAssertEqual(StatusWording.kind(for: entry("E", daysAgo: 0, imported: 0, outcome: .finished)), .nothingNew)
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
            title: "Card A: Done", body: "732 photos added to Photos. All originals are copied. Before you format the card, run Check Before Formatting."))

        var gone = input(.ended, added: 120, total: 404)
        gone.cardName = "Card B"
        gone.pauseCause = .disconnected
        gone.cardConnected = false
        XCTAssertEqual(content(gone), ImportNotificationContent(
            title: "Card B: Needs You",
            body: "\u{201C}Card B\u{201D} was disconnected at 120 of 404. 120 photos are in Photos. Reconnect the card to import the remaining 284."))

        var ios = input(.ended)
        ios.pauseCause = .iOS
        XCTAssertEqual(content(ios)?.body, "The import paused at 298 of 732 while the app was in the background. Open the app to continue.")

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

    // MARK: Adjust Capture Time and Match Locations (spec 2.13, 2.14)

    func testDetectsAWholeHourCameraClockOffset() {
        let base = Date(timeIntervalSince1970: 1_780_000_000)
        let early = (0..<10).map { i -> (camera: Date, phone: Date) in
            let camera = base.addingTimeInterval(TimeInterval(i * 600))
            return (camera, camera.addingTimeInterval(3600 + TimeInterval(i % 3) * 60))
        }
        XCTAssertEqual(CaptureTimeShift.detectHours(pairs: early), 1, "the camera is 1 hour early: shift by +1")
        let right = (0..<10).map { i -> (camera: Date, phone: Date) in
            let camera = base.addingTimeInterval(TimeInterval(i * 600))
            return (camera, camera.addingTimeInterval(120))
        }
        XCTAssertNil(CaptureTimeShift.detectHours(pairs: right))
        XCTAssertNil(CaptureTimeShift.detectHours(pairs: Array(early.prefix(2))), "too few to say")
        let scattered = (0..<10).map { i -> (camera: Date, phone: Date) in
            let camera = base.addingTimeInterval(TimeInterval(i * 600))
            return (camera, camera.addingTimeInterval(TimeInterval(i * 1000)))
        }
        XCTAssertNil(CaptureTimeShift.detectHours(pairs: scattered), "no clear whole-hour difference")
    }

    func testCaptureTimeWording() {
        XCTAssertEqual(CaptureTimeShift.title(card: "Card A", detectedHours: 1),
                       "Photos from \u{201C}Card A\u{201D} look 1 hour early compared with photos taken on this iPhone at about the same time.")
        XCTAssertEqual(CaptureTimeShift.title(card: "Card A", detectedHours: nil), "Shift the capture time of photos from \u{201C}Card A\u{201D}")
        XCTAssertEqual(CaptureTimeShift.buttonLabel(photos: 732, hours: 1, minutes: 0), "Shift 732 Photos by +1 Hour")
        XCTAssertEqual(CaptureTimeShift.buttonLabel(photos: 732, hours: -2, minutes: -30), "Shift 732 Photos by -2 Hours 30 Min")
        XCTAssertEqual(CaptureTimeShift.buttonLabel(photos: 732, hours: 0, minutes: 0), "Choose a Shift")
        XCTAssertEqual(CaptureTimeShift.undoTitle(photos: 732, hours: 1, minutes: 0), "Shifted the capture time of 732 photos by +1 hour")
        let footer = CaptureTimeShift.footer(photos: 732, card: "Card A")
        XCTAssertTrue(footer.contains("(metadata)"))
        XCTAssertTrue(footer.contains("Your original image files are not changed."))
    }

    func testLocationMatchingGroupsAndConfidence() {
        let base = Date(timeIntervalSince1970: 1_780_000_000)
        let phone = [LocationPoint(date: base, latitude: 12.3456, longitude: 98.7654),
                     LocationPoint(date: base.addingTimeInterval(600), latitude: 12.3460, longitude: 98.7650),
                     LocationPoint(date: base.addingTimeInterval(4 * 3600), latitude: 13.0, longitude: 99.0)]
        let photos: [(id: String, date: Date)] = [
            ("a", base.addingTimeInterval(60)), ("b", base.addingTimeInterval(540)),         // close: high
            ("c", base.addingTimeInterval(4 * 3600 + 1200)),                                  // 20 min away: low
            ("d", base.addingTimeInterval(2 * 3600))                                          // nothing within 30 min
        ]
        let result = LocationMatcher.match(photos: photos, phone: phone)
        XCTAssertEqual(result.unmatched, 1)
        XCTAssertEqual(result.groups.count, 2)
        XCTAssertEqual(result.groups[0].matches.map { $0.photoID }, ["a", "b"])
        XCTAssertEqual(result.groups[0].confidence, .high)
        XCTAssertTrue(result.groups[0].includedByDefault)
        XCTAssertEqual(result.groups[1].confidence, .low)
        XCTAssertFalse(result.groups[1].includedByDefault, "Low is off by default")
        XCTAssertEqual(result.groups[0].matches.first?.point.latitude, 12.3456, "each photo gets its nearest iPhone point")
    }

    func testLocationWording() {
        XCTAssertEqual(LocationMatcher.coordinates(LocationPoint(date: Date(), latitude: 12.3456, longitude: -98.7654)),
                       "12.3456\u{00B0} N, 98.7654\u{00B0} W")
        XCTAssertEqual(LocationMatcher.spreadText(points: 9, metres: 540), "9 points within 600 m")
        XCTAssertEqual(LocationMatcher.spreadText(points: 1, metres: 2_340), "1 point within 2.4 km")
        XCTAssertEqual(LocationMatcher.buttonLabel(photos: 688), "Add Location to 688 Photos")
        XCTAssertEqual(LocationMatcher.buttonLabel(photos: 0), "Choose a Group")
        XCTAssertEqual(LocationMatcher.headline(matchable: 688, total: 732),
                       "688 of 732 photos can get a location from photos taken with this iPhone at about the same time.")
        XCTAssertTrue(LocationMatcher.footer.contains("(metadata)"))
        XCTAssertEqual(LocationMatcher.undoTitle(photos: 688), "Added a location to 688 photos")
        XCTAssertEqual(ImportNextStep.steps(cardIsFolder: false, canEditPhotos: true),
                       [.checkBeforeFormatting, .matchLocations, .adjustCaptureTime])
    }

    // MARK: Different card, storage figures, why nothing was imported

    func testDifferentCardConnected() throws {
        var input = ImportStatusInput(cardName: "Card B")
        input.otherCard = .init(name: "Card A", added: 298, left: 434)
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertEqual(block.status, .needsYou)
        XCTAssertEqual(block.title, "Different card connected")
        XCTAssertEqual(block.sentences, ["This is \u{201C}Card B\u{201D}. The unfinished import is from \u{201C}Card A\u{201D}.",
                                         "298 photos from \u{201C}Card A\u{201D} are in Photos. Nothing on \u{201C}Card B\u{201D} was changed.",
                                         "Connect \u{201C}Card A\u{201D} to import its remaining 434, or tap Open Card B to start a new import."])
        XCTAssertEqual(block.button?.label, "Open Card B")
        XCTAssertEqual(block.secondaryButton, .resumeLater)
        XCTAssertEqual(block.lists.first?.rows.map(\.label), ["Card A", "Card B"])
    }

    func testNotEnoughStorageFigures() throws {
        var full = input(.ended)
        full.pauseCause = .storage(needed: nil, free: 4_200_000_000)
        full.storageRemaining = 23_100_000_000
        full.storageWorking = 2_400_000_000
        let block = try XCTUnwrap(ImportStatusWording.block(full))
        let list = try XCTUnwrap(block.lists.first)
        XCTAssertEqual(list.title, "Storage on This iPhone")
        XCTAssertEqual(list.rows.map(\.label), ["Remaining 434 Photos", "Working Space", "Available Storage", "Free Up at Least"])
        XCTAssertEqual(list.rows[3].value, ImportFormat.bytes(21_300_000_000))
        XCTAssertEqual(block.sentences.last, "Free up at least \(ImportFormat.bytes(21_300_000_000)) on this iPhone, then tap Resume.")
    }

    func testNothingNewSaysWhyPerGroup() throws {
        var nothing = input(.ended, added: 10, total: 10)
        nothing.exclusions = ImportExclusions(alreadyInPhotos: 404, videosNotIncluded: 12, rawNotIncluded: 38)
        let block = try XCTUnwrap(ImportStatusWording.block(nothing))
        XCTAssertEqual(block.status, .nothingNew)
        XCTAssertEqual(block.lists.first?.title, "Why Nothing Was Imported")
        XCTAssertEqual(block.lists.first?.rows.map(\.label), ["Already in Photos", "Videos Not Included", "RAW Not Included"])
        XCTAssertEqual(block.lists.first?.rows[1].footnote, "Include Videos is off")
        XCTAssertEqual(block.lists.first?.rows[2].value, "38 files")
    }

    func testNothingAddedSomeNotCheckedNeedsYou() throws {
        var nothing = input(.ended, added: 10, total: 10)
        nothing.exclusions = ImportExclusions(alreadyInPhotos: 281, couldntCheck: 120, unreadable: 3)
        let block = try XCTUnwrap(ImportStatusWording.block(nothing))
        XCTAssertEqual(block.status, .needsYou, "anything unresolved is never Nothing New")
        XCTAssertEqual(block.title, "Nothing added, 123 not checked")
        XCTAssertEqual(block.sentences.first, "Nothing was added to Photos.")
        XCTAssertEqual(block.sentences.last, "Allow full access to Photos in Settings, then check the card again.")
        XCTAssertEqual(block.button, .openSettings)
        XCTAssertEqual(block.lists.first?.rows.filter(\.flagged).map(\.label), ["Can\u{2019}t Be Read", "Couldn\u{2019}t Check"])
    }

    /// Couldn't-check wording fits both add-only and limited access, and never says "limited" alone.
    func testCouldntCheckWordingFitsAddOnlyAccess() throws {
        var nothing = input(.ended, added: 10, total: 10)
        nothing.exclusions = ImportExclusions(couldntCheck: 4)
        let block = try XCTUnwrap(ImportStatusWording.block(nothing))
        XCTAssertTrue(block.sentences.contains { $0.hasPrefix("This app can\u{2019}t read your whole Photos library") })
        XCTAssertFalse(block.sentences.joined().contains("only part"))
        XCTAssertEqual(block.lists.first?.rows.last?.footnote, "Can\u{2019}t read all of Photos")
        XCTAssertEqual(PhotosWording.addOnlyNote, "sent to Photos (can\u{2019}t check: this app can only add to Photos)")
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
        XCTAssertEqual(block.secondaryButton, .checkRAWs(pairs: 12))
        XCTAssertEqual(block.secondaryButton?.label, "Check RAWs Now")

        var running = ImportStatusInput(cardName: "Card A")
        running.stage = .running
        running.total = 40
        running.rawCheckPending = 1
        XCTAssertEqual(ImportStatusWording.block(running)?.sentences, ["Checking RAWs: 1 pair"])
    }
}
