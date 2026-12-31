import XCTest
@testable import CameraTransfer

/// "Already in Photos" from the library itself: a card imported on one device and synced to another by
/// iCloud Photos is not offered again on the second. Synthetic names, times and records only; the
/// Photos read is always injected (no real Photos access).
final class LibraryCheckImportTests: XCTestCase {
    /// A fixed capture second (zone-less camera time, as the card reports it).
    private let shot = Date(timeIntervalSince1970: 1_790_000_000)

    private func item(_ name: String, at date: Date?, folder: String = "DCIM/100TEST", size: Int64 = 1000) -> ImportItem {
        ImportItem(id: folder + "/" + name, filename: name, relativePath: folder + "/" + name,
                   kind: ImportMediaKind.classify(name) ?? .photo, size: size, captureDate: date)
    }

    private func record(_ id: String, _ names: [String], at date: Date) -> LibraryAssetRecord {
        LibraryAssetRecord(id: id, filenames: names.map { $0.uppercased() },
                           created: Int64(date.timeIntervalSince1970.rounded(.down)), width: 0, height: 0)
    }

    /// The card's check as the import screen makes it: one bounded read (injected), offsets of this card.
    private func reasons(_ items: [ImportItem], library: [LibraryAssetRecord]) -> [String: ImportedReason] {
        var reads = 0
        let provider = CardLibraryLookup.provider(for: items) { ranges, keep in
            reads += 1
            XCTAssertFalse(ranges.isEmpty)
            return library.filter { keep($0.created.map { Date(timeIntervalSince1970: TimeInterval($0)) }) }
        }
        XCTAssertEqual(reads, 1, "one read for the whole card, never one per item")
        let checker = ImportedChecker(providers: [provider]).restrictingLibraryOffsets(to: items)
        var result: [String: ImportedReason] = [:]
        for item in items { if let reason = checker.reason(for: item) { result[item.id] = reason } }
        return result
    }

    // MARK: Matching

    func testSameNameAndSameSecondIsAlreadyInPhotos() {
        let card = [item("P1010001.JPG", at: shot)]
        XCTAssertEqual(reasons(card, library: [record("A", ["P1010001.JPG"], at: shot)]),
                       ["DCIM/100TEST/P1010001.JPG": .inPhotosLibrary])
    }

    func testTheCardsOwnWholeHourZoneIsAcceptedOnlyWhenTheCardAgrees() {
        // Photos dates the other device's copies in its time zone: every photo of the card is 8 hours off.
        let zone: TimeInterval = -8 * 3600
        let card = (1...5).map { item(String(format: "P10100%02d.JPG", $0), at: shot.addingTimeInterval(Double($0) * 10)) }
        var library = card.enumerated().map { index, item in
            record("A\(index)", [item.filename], at: item.captureDate!.addingTimeInterval(zone))
        }
        XCTAssertEqual(reasons(card, library: library).count, 5)
        // One more file of the same name 3 hours off (a wrapped counter, another photo): not the card's offset.
        let odd = item("P1010099.JPG", at: shot.addingTimeInterval(500))
        library.append(record("B", ["P1010099.JPG"], at: odd.captureDate!.addingTimeInterval(3 * 3600)))
        XCTAssertNil(reasons(card + [odd], library: library)[odd.id], "a different hour offset than the card's is not the same photo")
    }

    func testSameNameAnotherSecondIsNew() {
        let card = [item("P1010001.JPG", at: shot)]
        for seconds: TimeInterval in [3, 7, 60, -5] {
            XCTAssertTrue(reasons(card, library: [record("A", ["P1010001.JPG"], at: shot.addingTimeInterval(seconds))]).isEmpty,
                          "\(seconds) s apart is another photo with a reused name")
        }
    }

    func testSameSecondAnotherNameIsNew() {
        let card = [item("P1010001.JPG", at: shot)]
        XCTAssertTrue(reasons(card, library: [record("A", ["P1010002.JPG"], at: shot)]).isEmpty)
        XCTAssertTrue(reasons(card, library: [record("A", ["P1010001.ORF"], at: shot)]).isEmpty,
                      "the RAW of the same shot is not the JPEG")
    }

    func testAnItemWithNoDateIsNeverMatched() {
        let card = [item("P1010001.JPG", at: nil)]
        let provider = CardLibraryLookup.provider(for: card) { _, _ in
            XCTFail("no dates: nothing to read")
            return []
        }
        XCTAssertNil(provider.importedReason(for: card[0]))
    }

    // MARK: RAW + JPEG

    func testPairWithOnlyTheJPEGInPhotosStillImportsTheRAW() {
        let jpeg = item("P1010001.JPG", at: shot)
        let raw = item("P1010001.ORF", at: shot, size: 9000)
        let found = reasons([jpeg, raw], library: [record("A", ["P1010001.JPG"], at: shot)])
        XCTAssertEqual(found, [jpeg.id: .inPhotosLibrary], "the RAW is not in Photos")

        let split = CullImportDuplicates.split([ImportUnit(items: [jpeg, raw])], checker: checker(library: [record("A", ["P1010001.JPG"], at: shot)], items: [jpeg, raw]))
        XCTAssertTrue(split.already.isEmpty, "a pair whose RAW is missing is not already imported")
        XCTAssertEqual(split.new.map(\.id), [raw.id], "only the RAW goes in")
    }

    func testPairWithOnlyTheRAWInPhotosStillImportsTheJPEG() {
        let jpeg = item("P1010001.JPG", at: shot)
        let raw = item("P1010001.ORF", at: shot, size: 9000)
        XCTAssertEqual(reasons([jpeg, raw], library: [record("A", ["P1010001.ORF"], at: shot)]), [raw.id: .inPhotosLibrary])
    }

    func testPairInPhotosAsOneItemIsAlreadyImported() {
        let jpeg = item("P1010001.JPG", at: shot)
        let raw = item("P1010001.ORF", at: shot, size: 9000)
        let library = [record("A", ["P1010001.JPG", "P1010001.ORF"], at: shot)]
        XCTAssertEqual(reasons([jpeg, raw], library: library).count, 2)
        let split = CullImportDuplicates.split([ImportUnit(items: [jpeg, raw])], checker: checker(library: library, items: [jpeg, raw]))
        XCTAssertEqual(split.already.count, 1)
        XCTAssertTrue(split.new.isEmpty)
    }

    private func checker(library: [LibraryAssetRecord], items: [ImportItem]) -> ImportedChecker {
        CullImportDuplicates.checker(includeLibraryIndex: true, cardLibrary: library, indexRecords: { [] })
    }

    // MARK: Import screen

    @MainActor
    private func model(_ items: [ImportItem], library: [LibraryAssetRecord]) -> ImporterModel {
        let model = ImporterModel()
        model.reviewHistory = ReviewHistoryStore(directory: CullTestSupport.temporaryDirectory(), legacyDecisionsURL: nil)
        model.options = ImportOptions()
        model.extraProviders = [LibraryIndexProvider(records: library)]
        model.addScanned(items)
        model.recomputeImported()
        return model
    }

    @MainActor
    func testALibraryMatchCountsAsAlreadyInPhotosNotAsNewOrFailed() {
        let a = item("P1010001.JPG", at: shot)
        let b = item("P1010002.JPG", at: shot.addingTimeInterval(4))
        let model = model([a, b], library: [record("A", ["P1010001.JPG"], at: shot)])
        XCTAssertEqual(model.importedReasons, [a.id: .inPhotosLibrary])
        XCTAssertEqual(model.plannedUnits.map(\.primary.id), [b.id], "only the photo not in Photos is imported")
        XCTAssertEqual(model.alreadyInPhotosCount, 1)
        XCTAssertEqual(model.currentExclusions.alreadyInPhotos, 1)
        XCTAssertEqual(model.currentExclusions.unresolved, 0, "not counted as a problem")
        XCTAssertEqual(ImportedReason.inPhotosLibrary.label, "Already in Photos")
        model.filter.notYetImported = false
        model.applyFilter()
        XCTAssertEqual(model.sections.last?.fixedTitle, "Already in Photos", "shown apart with All Photos")
    }

    @MainActor
    func testAllPhotosShowsAndImportsALibraryMatchOnPurpose() {
        let a = item("P1010001.JPG", at: shot)
        let model = model([a], library: [record("A", ["P1010001.JPG"], at: shot)])
        XCTAssertTrue(model.plannedUnits.isEmpty)
        model.filter.notYetImported = false
        model.applyFilter()
        XCTAssertEqual(model.visible.map(\.id), [a.id])
        model.setSelection([a.id])
        XCTAssertEqual(model.plannedUnits.map(\.primary.id), [a.id])
    }

    @MainActor
    func testPairWithOnlyTheJPEGInPhotosOffersTheRAWOnTheImportScreen() {
        let jpeg = item("P1010001.JPG", at: shot)
        let raw = item("P1010001.ORF", at: shot, size: 9000)
        let model = model([jpeg, raw], library: [record("A", ["P1010001.JPG"], at: shot)])
        XCTAssertNil(model.importedReasons[raw.id])
        XCTAssertEqual(model.plannedUnits.flatMap { $0.items.map(\.id) }, [raw.id])
    }

    // MARK: No read access

    func testWithoutReadAccessNothingIsReadAndCullImportIsAsBefore() async {
        let units = [ImportUnit(items: [item("P1010001.JPG", at: shot)])]
        let records = await CullImportDuplicates.libraryRecords(for: units, canRead: false) { _, _ in
            XCTFail("no read without Full library access")
            return []
        }
        XCTAssertTrue(records.isEmpty)
        let checker = CullImportDuplicates.checker(includeLibraryIndex: false, cardLibrary: records, indexRecords: {
            XCTFail("the index is not read either")
            return []
        })
        XCTAssertEqual(checker.providers.count, 1, "only this app's own record, as before")
        XCTAssertEqual(CullImportDuplicates.split(units, checker: checker).new.count, 1)
    }

    func testWithReadAccessCullImportReadsTheCardsTimesOnce() async {
        let units = [ImportUnit(items: [item("P1010001.JPG", at: shot)]), ImportUnit(items: [item("P1010002.JPG", at: shot.addingTimeInterval(9))])]
        let library = [record("A", ["P1010001.JPG"], at: shot)]
        let calls = LibraryCheckReadCounter()
        let records = await CullImportDuplicates.libraryRecords(for: units, canRead: true) { ranges, keep in
            calls.add()
            XCTAssertFalse(ranges.isEmpty)
            return library.filter { keep($0.created.map { Date(timeIntervalSince1970: TimeInterval($0)) }) }
        }
        XCTAssertEqual(calls.value, 1)
        let split = CullImportDuplicates.split(units, checker: CullImportDuplicates.checker(includeLibraryIndex: true, cardLibrary: records, indexRecords: { [] }))
        XCTAssertEqual(split.already.count, 1, "found without the whole-library index (another device's import)")
        XCTAssertEqual(split.new.map(\.primary.filename), ["P1010002.JPG"])
    }

    func testCullImportAcceptsOnlyTheCardsOwnHourOffset() {
        // Six photos found 2 hours off (the card's zone), one only 5 hours off: another photo with a reused name.
        let units = (1...7).map { ImportUnit(items: [item(String(format: "P10100%02d.JPG", $0), at: shot.addingTimeInterval(Double($0) * 30))]) }
        var library: [LibraryAssetRecord] = []
        for (index, unit) in units.enumerated() {
            let offset: TimeInterval = index == 6 ? 5 * 3600 : 2 * 3600
            library.append(record("A\(index)", [unit.primary.filename], at: unit.primary.captureDate!.addingTimeInterval(offset)))
        }
        let split = CullImportDuplicates.split(units, checker: CullImportDuplicates.checker(includeLibraryIndex: true, cardLibrary: [], indexRecords: { library }))
        XCTAssertEqual(split.already.count, 6)
        XCTAssertEqual(split.new.map(\.primary.filename), ["P1010007.JPG"])
    }

    // MARK: Card safety

    func testAMatchInPhotosNeverMakesTheCardSafeToErase() {
        let a = item("P1010001.JPG", at: shot)
        XCTAssertEqual(CardRemovalSafety.filesNotInAnyImport(listed: [a], sessions: [], forCard: "card-1",
                                                             reasons: [a.id: .inPhotosLibrary]), 1,
                       "found by name and time is not a copy this app made and checked: keep the card")
        XCTAssertEqual(CardRemovalSafety.filesNotInAnyImport(listed: [a], sessions: [], forCard: "card-1",
                                                             reasons: [a.id: .importedByImporter]), 0)
    }
}

private final class LibraryCheckReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    func add() { lock.lock(); count += 1; lock.unlock() }
}
