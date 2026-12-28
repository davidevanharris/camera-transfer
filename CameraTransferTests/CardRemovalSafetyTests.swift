import XCTest
@testable import CameraTransfer

/// "You can remove the card" must never show while some photo exists only on the card. One rule,
/// `CardRemovalSafety`, over every session of the card. Synthetic data only.
final class CardRemovalSafetyTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cardsafe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Helpers

    private func item(_ name: String) -> ImportItem {
        ImportItem(id: name, filename: name, relativePath: name, kind: .photo, size: 10)
    }

    private func record(_ name: String) -> StagedUnitRecord {
        StagedUnitRecord(files: [StagedFileRecord(item: item(name), stagedPath: "0/\(name)", sha256: nil)])
    }

    /// A session of `names` on `card`: `done` are in Photos, `staged` are copied here and not in Photos,
    /// the rest are only on the card.
    private func session(_ id: String, card: String = "card-1", names: [String], done: Set<String> = [],
                         staged: Set<String> = [], failed: Set<String> = [], volume: String? = nil) -> ImportSessionState {
        let header = ImportSessionState.Header(sessionID: id, sourceID: card, sourceName: "CARD_A", options: ImportOptions(),
                                               units: names.map { [$0] }, unitNames: names, startedAt: Date(timeIntervalSince1970: 9),
                                               sourceVolume: volume)
        var state = ImportSessionState(header: header)
        for name in names {
            if done.contains(name) {
                state.apply(.init(unitID: name, status: .done(assetIdentifier: "asset-\(name)")))
            } else if staged.contains(name) {
                state.apply(.init(unitID: name, status: .staged(record(name))))
            } else if failed.contains(name) {
                state.apply(.init(unitID: name, status: .failed("Input/output error")))
            }
        }
        return state
    }

    private func names(_ count: Int, prefix: String = "IMG_") -> [String] {
        (0..<count).map { "\(prefix)\($0).JPG" }
    }

    // MARK: The rule

    func testAPhotoOnlyOnTheCardIsCountedWhateverItsStatus() {
        let all = names(5)
        // 0 done, 1 staged, 2 failed (no copy), 3 skipped for space, 4 never reached.
        var state = session("s", names: all, done: [all[0]], staged: [all[1]], failed: [all[2]])
        state.apply(.init(unitID: all[3], status: .skippedForSpace("No room")))
        XCTAssertEqual(CardRemovalSafety.photosOnlyOnCard(state), 3, "failed, skipped and never reached are only on the card")
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [state], forCard: "card-1"), .keep(3))
    }

    func testEverythingInPhotosOrKeptHereIsSafe() {
        let all = names(4)
        var state = session("s", names: all, done: [all[0]], staged: [all[1]])
        state.apply(.init(unitID: all[2], status: .rawCheckPending(assetIdentifier: "a")))
        state.apply(.init(unitID: all[3], status: .alreadyImported))
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [state], forCard: "card-1"), .safe)
    }

    func testAnUnfinishedSessionOfTheSameCardBlocksASafeVerdictForAFinishedOne() {
        let finished = session("B", names: names(10, prefix: "NEW_"), done: Set(names(10, prefix: "NEW_")))
        let unfinished = session("A", names: names(200), done: Set(names(12)))
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [finished], forCard: "card-1"), .safe)
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [finished, unfinished], forCard: "card-1"), .keep(188))
    }

    func testAnotherCardsSessionDoesNotCount() {
        let other = session("X", card: "card-2", names: names(5))
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [other], forCard: "card-1"), .safe)
    }

    func testTheSameCardIsRecognisedByVolumeWhenItsSourceIDChanged() {
        let old = session("A", card: "folder::/old", names: names(3), volume: "vol-1")
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [old], forCard: "folder::/new"), .safe)
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [old], forCard: "folder::/new", volume: "vol-1"), .keep(3))
    }

    func testTheSameSessionPassedTwiceIsCountedOnce() {
        let state = session("A", names: names(4))
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [state, state], forCard: "card-1"), .keep(4))
        XCTAssertEqual(CardRemovalSafety.merged(journal: [state], live: state).count, 1)
    }

    // MARK: PROVEN path 1: a staged-only run said "You can remove the card"

    /// After the app was ended while the card was not readable, the run that adds the copied photos
    /// (`stagedOnly`) counts as "step 2". It said "All originals copied. You can remove the card."
    /// with 188 photos only on the card. `needCard` is the journal's own count; it was ignored.
    func testStagedOnlyStepTwoDoesNotSayRemoveTheCardWhileNeedCardIsAboveZero() throws {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .running
        input.stagedOnly = true
        input.total = 897
        input.added = 400
        input.needCard = 188
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertNil(block.cardDoneLine, "no green check while 188 photos are only on the card")
        XCTAssertEqual(block.cardKeepLine, "Keep the card: 188 photos are only on it.")
        XCTAssertEqual(block.step, "Step 2 of 2")
    }

    func testStagedOnlyStepTwoWithTheVerdictOverEverySession() throws {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .running
        input.stagedOnly = true
        input.cardFinished = true
        input.total = 20
        input.added = 5
        input.cardNeeded = 1
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertNil(block.cardDoneLine)
        XCTAssertEqual(block.cardKeepLine, "Keep the card: 1 photo is only on it.")
    }

    func testStepTwoStillSaysRemoveWhenNothingIsOnlyOnTheCard() throws {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .running
        input.cardFinished = true
        input.total = 20
        input.added = 5
        input.needCard = 0
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertEqual(block.cardDoneLine, CardRemovalWording.unplugLine)
        XCTAssertNil(block.cardKeepLine)
    }

    func testTheResumeUnitsOfAStagedOnlyRunLeaveTheUnlistedOnesOnTheCard() {
        let all = names(3)
        let state = session("A", names: all, staged: [all[0]])
        let built = ImportResumeUnits.build(state: state, listed: [:], cardIsOpen: false)
        XCTAssertEqual(built.units.count, 1)
        XCTAssertEqual(built.unlisted, [all[1], all[2]])
        XCTAssertEqual(state.remainingNeedingCardIDs, [all[1], all[2]])
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [state], forCard: "card-1"), .keep(2))
    }

    // MARK: PROVEN path 2: a resume that does not retry failed units finishes "off the card"

    private func makeSource(_ names: [String]) -> InMemoryImportSource {
        var items: [ImportItem] = []
        var files: [String: Data] = [:]
        for (index, name) in names.enumerated() {
            let data = Data(repeating: UInt8(index + 1), count: 200 + index)
            let entry = ImportItem(id: "DCIM/100/" + name, filename: name, relativePath: "DCIM/100/" + name,
                                   kind: .photo, size: Int64(data.count),
                                   captureDate: ImporterTests.base.addingTimeInterval(TimeInterval(index * 10)),
                                   modified: ImporterTests.base.addingTimeInterval(TimeInterval(index * 10)))
            items.append(entry)
            files[entry.id] = data
        }
        return InMemoryImportSource(id: "memory", items: items, files: files)
    }

    private func makeEngine(_ source: ImportSource, _ destination: ImportDestination) -> ImportEngine {
        ImportEngine(source: source, destination: destination,
                     journal: ImportJournal(directory: directory.appendingPathComponent("journal")),
                     ledger: ImportLedger(fileURL: directory.appendingPathComponent("ledger.jsonl")),
                     log: ImportLog(fileURL: directory.appendingPathComponent("log.txt")),
                     stagingRoot: directory.appendingPathComponent("staging"),
                     freeSpace: { nil })
    }

    /// First run: B cannot be read (it stays only on the card). Resume (Try Again not tapped): the
    /// engine's run has nothing to do, reports the card "finished" and the old text said "you can
    /// remove it". The journal still holds B only on the card.
    func testAResumeThatSkipsAFailedUnitDoesNotMakeTheCardRemovable() async throws {
        let source = makeSource(["A.JPG", "B.JPG", "C.JPG"])
        source.errorsByID["DCIM/100/B.JPG"] = NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
        let destination = FakeBatchDestination()
        let engine = makeEngine(source, destination)
        let units = ImportPlanner.units(for: source.items, options: ImportOptions())
        let begun = try engine.begin(units: units, options: ImportOptions())
        let (_, first) = await engine.run(state: begun, units: units, includeFailed: false, mode: .pipelined,
                                          isCancelled: { false }, onProgress: { _, _ in })
        XCTAssertEqual(first.remaining(includingFailed: true).count, 1)

        var engineSaidFinished = false
        let (second, after) = await engine.run(state: first, units: units, includeFailed: false, mode: .pipelined,
                                               isCancelled: { false }, onProgress: { _, _ in },
                                               onCardFinished: { engineSaidFinished = true })
        XCTAssertTrue(engineSaidFinished || second.cardFinished,
                      "the run itself read nothing it had to: its own 'card finished' is true")
        XCTAssertEqual(ImportJournalCounts(after).needCard, 1)
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [after], forCard: "memory"), .keep(1))

        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .running
        input.cardFinished = true
        input.total = 3
        input.added = 2
        input.cardNeeded = CardRemovalSafety.verdict(sessions: [after], forCard: "memory").count
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertNil(block.cardDoneLine)
        XCTAssertEqual(block.cardKeepLine, "Keep the card: 1 photo is only on it.")
    }

    // MARK: Every surface

    func testDoneOfASecondSessionDoesNotSayRemoveTheCardWhileTheFirstNeedsIt() throws {
        let unfinished = session("A", names: names(200), done: Set(names(12)))
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .ended
        input.total = 10
        input.added = 10
        input.newlyAdded = 10
        input.cardNeeded = CardRemovalSafety.verdict(sessions: [unfinished], forCard: "card-1").count
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertEqual(block.status, .done)
        XCTAssertNil(block.cardDoneLine)
        XCTAssertEqual(block.cardKeepLine, "Keep the card: 188 photos are only on it.")
        let note = try XCTUnwrap(ImportNotificationWording.content(card: "Card A", block: block, input: input))
        XCTAssertFalse(note.body.contains("remove the card"), note.body)
        XCTAssertFalse(note.body.contains("All originals are copied"), note.body)
        XCTAssertEqual(note.body, "10 photos added to Photos. Keep the card: 188 photos are only on it.")
    }

    func testDoneNotificationKeepsItsWordsWhenTheCardIsSafe() {
        XCTAssertEqual(CardRemovalWording.doneNotification(added: 1, verdict: .safe),
                       "1 photo added to Photos. All originals are copied. Before you format the card, run Check Before Formatting.")
    }

    func testTheRAWUnconfirmedBlockNeverShowsAGreenCheckWhileThePhotosAreOnlyOnTheCard() throws {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .ended
        input.total = 10
        input.added = 10
        input.rawUnconfirmed = 2
        input.cardNeeded = 3
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertNil(block.cardDoneLine)
        XCTAssertEqual(block.cardKeepLine, "Keep the card: 3 photos are only on it.")
    }

    func testTheVoiceOverMessageDoesNotSayRemoveItWhileAnotherSessionNeedsTheCard() {
        let text = ImportCardStage.message(notCopied: 0, keepForDelete: false, cardNeeded: 188)
        XCTAssertFalse(text.contains("remove it"), text)
        XCTAssertTrue(text.hasPrefix("Keep the card: 188 photos are only on it."), text)
        XCTAssertTrue(ImportCardStage.message(notCopied: 0, keepForDelete: false).contains("you can remove it"))
    }

    // MARK: Files no import took (audit finding 1)

    private func listed(_ names: [String]) -> [ImportItem] {
        names.map { name in
            ImportItem(id: name, filename: name, relativePath: name,
                       kind: ImportMediaKind.classify(name) ?? .photo, size: 10)
        }
    }

    /// JPEG Only: the RAWs never became units, so the verdict over the sessions was "safe" and the
    /// Done block said "You can remove the card" with every RAW only on the card.
    func testAJPEGOnlyImportCountsTheRAWsLeftOnTheCard() throws {
        let card = listed(["A.JPG", "A.ARW", "B.JPG", "B.ARW", "C.MP4"])
        let imported = session("S", names: ["A.JPG", "B.JPG"], done: ["A.JPG", "B.JPG"])
        XCTAssertEqual(CardRemovalSafety.verdict(sessions: [imported], forCard: "card-1"), .safe,
                       "the old rule alone sees nothing wrong")
        let notImported = CardRemovalSafety.filesNotInAnyImport(listed: card, sessions: [imported], forCard: "card-1", reasons: [:])
        XCTAssertEqual(notImported, 3, "2 RAWs and a video were never imported")

        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .ended
        input.total = 2
        input.added = 2
        input.newlyAdded = 2
        input.notImported = notImported
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertEqual(block.status, .done)
        XCTAssertNil(block.cardDoneLine, "no green check while files no import took are on the card")
        XCTAssertEqual(block.cardKeepLine, "Everything in this import is copied. 3 other files on the card were not imported. Check before formatting.")
        let note = try XCTUnwrap(ImportNotificationWording.content(card: "Card A", block: block, input: input))
        XCTAssertEqual(note.body, "2 photos added to Photos. Everything in this import is copied. 3 other files on the card were not imported. Check before formatting.")
        XCTAssertFalse(note.body.contains("remove"), note.body)
    }

    func testFilesRecordedByAnEarlierImportOrInAnotherSessionDoNotCount() {
        let card = listed(["A.JPG", "B.JPG", "C.JPG", "D.JPG", "E.JPG"])
        let earlier = session("S1", names: ["A.JPG"], done: ["A.JPG"])
        let unfinished = session("S2", names: ["B.JPG"])
        let reasons: [String: ImportedReason] = ["C.JPG": .importedByImporter, "D.JPG": .legacyCardImport,
                                                 "E.JPG": .inPhotosLibrary]
        XCTAssertEqual(CardRemovalSafety.filesNotInAnyImport(listed: card, sessions: [earlier, unfinished],
                                                             forCard: "card-1", reasons: reasons), 1,
                       "only E: a name-and-time match in Photos is not a copy made by this app")
        let other = session("X", card: "card-2", names: ["A.JPG"], done: ["A.JPG"])
        XCTAssertEqual(CardRemovalSafety.filesNotInAnyImport(listed: card, sessions: [other], forCard: "card-1", reasons: reasons), 3,
                       "another card's session covers nothing here: A, B and E")
    }

    func testRejectedUnselectedAndSkippedRAWsCount() {
        // Rejected in Cull, not selected, a RAW left out for its field JPEG: none is a unit.
        let card = listed(["KEEP.JPG", "REJECTED.JPG", "UNSELECTED.JPG", "FIELD.ARW"])
        let state = session("S", names: ["KEEP.JPG"], done: ["KEEP.JPG"])
        XCTAssertEqual(CardRemovalSafety.filesNotInAnyImport(listed: card, sessions: [state], forCard: "card-1",
                                                             reasons: ["FIELD.ARW": .addedByApp]), 3)
    }

    func testStepTwoAndTheVoiceOverMessageDoNotSayRemoveWhileFilesWereNotImported() throws {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .running
        input.cardFinished = true
        input.total = 20
        input.added = 5
        input.notImported = 1
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertNil(block.cardDoneLine)
        XCTAssertEqual(block.cardKeepLine, "Everything in this import is copied. 1 other file on the card was not imported. Check before formatting.")
        let text = ImportCardStage.message(notCopied: 0, keepForDelete: false, notImported: 4)
        XCTAssertFalse(text.contains("remove"), text)
        XCTAssertTrue(text.hasPrefix("Everything in this import is copied. 4 other files on the card were not imported."), text)
    }

    func testPhotosOnlyOnTheCardStillWinOverFilesNotImported() throws {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .ended
        input.total = 10
        input.added = 10
        input.newlyAdded = 10
        input.cardNeeded = 2
        input.notImported = 5
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertEqual(block.cardKeepLine, "Keep the card: 2 photos are only on it.")
        XCTAssertEqual(CardRemovalWording.doneNotification(added: 10, verdict: .keep(2), notImported: 5),
                       "10 photos added to Photos. Keep the card: 2 photos are only on it.")
    }

    // MARK: Words

    func testWordsUseSingularFormsAndThousandsSeparators() {
        XCTAssertEqual(CardRemovalWording.keepLine(1), "Keep the card: 1 photo is only on it.")
        XCTAssertEqual(CardRemovalWording.keepLine(1_234), "Keep the card: \((1_234).formatted()) photos are only on it.")
        XCTAssertEqual(CardRemovalWording.stepTwoLine(188), "Keep the card: 188 photos are only on it.")
        XCTAssertEqual(CardRemovalWording.warning(188), "Keep the card: 188 photos are only on it.")
        XCTAssertEqual(CardRemovalWording.warning(1), "Keep the card: 1 photo is only on it.")
    }

    // MARK: "Not found on the card"

    func testNotFoundScreenSaysThePossibilityOfAFormattedCardPlainly() throws {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .unfinished
        input.total = 897
        input.added = 709
        input.needCard = 188
        input.pauseCause = .notListed
        input.cardShowsNone = true
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertEqual(block.title, "188 photos not found on \u{201C}Card A\u{201D}")
        XCTAssertTrue(block.sentences.contains(CardRemovalWording.cardShowsNone))
        XCTAssertTrue(CardRemovalWording.cardShowsNone.contains("stop using it"))
        XCTAssertTrue(CardRemovalWording.cardShowsNone.contains("often be recovered"))
        XCTAssertFalse(CardRemovalWording.cardShowsNone.lowercased().contains("will be recovered"), "no promise")
        XCTAssertEqual(block.button, .readAgain, "Try Again stays")
        XCTAssertTrue(block.sentences.contains("Check that this is the right card, then tap Try Again to read it again."))
    }

    /// The card shows none of the photos: the screen says one true thing, never also "still on the card".
    func testNotFoundOnACardShowingNoneNeverSaysTheyAreStillOnIt() throws {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .ended
        input.total = 217
        input.added = 0
        input.needCard = 217
        input.cardNeeded = 217
        input.pauseCause = .notListed
        input.cardShowsNone = true
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        let text = block.sentences.joined(separator: " ")
        XCTAssertTrue(block.cardShowsNone)
        XCTAssertFalse(text.contains("still on"), text)
        XCTAssertFalse(text.contains("0 photos are in Photos"), text)
        XCTAssertTrue(text.contains("None of these photos are in Photos yet."), text)
        XCTAssertNil(block.cardKeepLine)
        XCTAssertNil(block.cardDoneLine)
    }

    func testInPhotosLineNeverSaysZero() {
        XCTAssertEqual(ImportStatusWording.inPhotosLine(0), "None of these photos are in Photos yet.")
        XCTAssertEqual(ImportStatusWording.inPhotosLine(1), "1 photo is in Photos.")
        XCTAssertEqual(ImportStatusWording.inPhotosLine(709), "709 photos are in Photos.")
    }

    func testNotFoundScreenIsUnchangedWhenTheCardStillShowsSomething() throws {
        var input = ImportStatusInput(cardName: "Card A")
        input.stage = .unfinished
        input.total = 897
        input.added = 709
        input.needCard = 188
        input.pauseCause = .notListed
        let block = try XCTUnwrap(ImportStatusWording.block(input))
        XCTAssertFalse(block.sentences.contains(CardRemovalWording.cardShowsNone))
        XCTAssertFalse(block.cardShowsNone)
        XCTAssertEqual(block.sentences.count, 3)
    }

    // MARK: Discarding a record

    func testDiscardingAnImportWarnsAboutPhotosOnlyOnTheCard() {
        let state = session("A", names: names(5), done: Set(names(5).prefix(2)))
        let message = ImportSessionWording.discardMessage(state)
        XCTAssertTrue(message.contains("3 photos are only on CARD_A"), message)
        XCTAssertTrue(message.contains("gone for good"), message)
    }
}
