import XCTest
@testable import CameraTransfer

/// The list of photos only on a card (for checking a recovery against it). Synthetic names, sizes and
/// times only.
final class MissingPhotosTests: XCTestCase {
    private var directory: URL!
    private let us = Locale(identifier: "en_US")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Helpers

    /// 2026-12-19 00:00:00 as a camera-clock value (stored as UTC), plus `seconds`.
    private func clock(_ seconds: TimeInterval, day: Int = 0) -> Date {
        Date(timeIntervalSince1970: 1_797_638_400 + TimeInterval(day) * 86_400 + seconds)
    }

    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0, day: Int = 0) -> Date {
        clock(TimeInterval(hour * 3600 + minute * 60 + second), day: day)
    }

    private struct Unit {
        var names: [String]
        var bytes: Int64? = 1_000
        var date: Date? = nil
    }

    private func session(_ id: String, card: String = "card-1", cardName: String = "CARD_A", units: [Unit],
                         started: TimeInterval = 9, withDates: Bool = true, withBytes: Bool = true) -> ImportSessionState {
        let ids = units.map { unit in unit.names.map { "DCIM/100TEST/" + $0 } }
        let header = ImportSessionState.Header(sessionID: id, sourceID: card, sourceName: cardName, options: ImportOptions(),
                                               units: ids, unitNames: units.map { $0.names.joined(separator: " + ") },
                                               startedAt: Date(timeIntervalSince1970: started), sourceVolume: nil,
                                               unitBytes: withBytes ? units.map { $0.bytes ?? 0 } : nil,
                                               unitCaptureDates: withDates ? units.map(\.date) : nil)
        return ImportSessionState(header: header)
    }

    private func unitID(_ names: [String]) -> String { names.map { "DCIM/100TEST/" + $0 }.joined(separator: "+") }

    private func pair(_ stem: String, bytes: Int64? = 30_000_000, date: Date? = nil) -> Unit {
        Unit(names: [stem + ".JPG", stem + ".ORF"], bytes: bytes, date: date)
    }

    private func jpeg(_ stem: String, bytes: Int64? = 5_000_000, date: Date? = nil) -> Unit {
        Unit(names: [stem + ".JPG"], bytes: bytes, date: date)
    }

    private func stagedRecord(_ names: [String]) -> StagedUnitRecord {
        StagedUnitRecord(files: names.map {
            StagedFileRecord(item: ImportItem(id: "DCIM/100TEST/" + $0, filename: $0, relativePath: "DCIM/100TEST/" + $0,
                                              kind: .photo, size: 10),
                             stagedPath: "0/" + $0, sha256: nil)
        })
    }

    // MARK: Which units are listed (the rule of CardRemovalSafety)

    func testListsOnlyUnitsThatNeedTheCard() {
        let units = (0..<8).map { jpeg("IMG_000\($0)") }
        var state = session("s", units: units)
        func id(_ index: Int) -> String { unitID(units[index].names) }
        state.apply(.init(unitID: id(0), status: .done(assetIdentifier: "a")))
        state.apply(.init(unitID: id(1), status: .alreadyImported))
        state.apply(.init(unitID: id(2), status: .rawCheckPending(assetIdentifier: "b")))
        state.apply(.init(unitID: id(3), status: .inPhotosRAWUnconfirmed(assetIdentifier: "c")))
        state.apply(.init(unitID: id(4), status: .staged(stagedRecord(units[4].names))))
        state.apply(.init(unitID: id(5), status: .failed("Input/output error")))
        state.apply(.init(unitID: id(6), status: .skippedForSpace("No room")))
        // 7 never reached (pending)
        let listed = MissingPhotos.list(sessions: [state], forCard: "card-1").map(\.id)
        XCTAssertEqual(listed, [id(5), id(6), id(7)])
        XCTAssertEqual(listed.count, CardRemovalSafety.photosOnlyOnCard(state) )
    }

    func testAFailedUnitWhoseCopyIsKeptHereIsNotListed() {
        let units = [jpeg("IMG_0001"), jpeg("IMG_0002")]
        var state = session("s", units: units)
        state.apply(.init(unitID: unitID(units[0].names), status: .staged(stagedRecord(units[0].names))))
        state.apply(.init(unitID: unitID(units[0].names), status: .failed("Photos did not take it")))
        XCTAssertEqual(MissingPhotos.list(sessions: [state], forCard: "card-1").map(\.id), [unitID(units[1].names)])
    }

    func testOtherCardsAreNotListedAndASessionPassedTwiceCountsOnce() {
        let mine = session("s", units: [jpeg("IMG_0001")])
        let other = session("t", card: "card-2", units: [jpeg("IMG_0002")])
        let list = MissingPhotos.list(sessions: [mine, other, mine], forCard: "card-1")
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.sourceID, "card-1")
    }

    func testAPhotoInTwoSessionsOfTheCardIsListedOnce() {
        let a = session("a", units: [jpeg("IMG_0001"), jpeg("IMG_0002")], started: 1)
        let b = session("b", units: [jpeg("IMG_0002"), jpeg("IMG_0003")], started: 2)
        let names = MissingPhotos.list(sessions: [b, a], forCard: "card-1").map { $0.fileNames[0] }
        XCTAssertEqual(names, ["IMG_0001.JPG", "IMG_0002.JPG", "IMG_0003.JPG"])
    }

    // MARK: Ordering

    func testOldestFirstWhenEveryPhotoHasATime() {
        let units = [jpeg("IMG_0003", date: at(15, 2)), jpeg("IMG_0001", date: at(14, 14)), jpeg("IMG_0002", date: at(14, 14))]
        let list = MissingPhotos.list(sessions: [session("s", units: units)], forCard: "card-1")
        XCTAssertEqual(list.map { $0.fileNames[0] }, ["IMG_0001.JPG", "IMG_0002.JPG", "IMG_0003.JPG"])
    }

    func testKeepsImportOrderWhenSomeTimesAreMissing() {
        let units = [jpeg("IMG_0002", date: at(15, 2)), jpeg("IMG_0001", date: nil), jpeg("IMG_0003", date: at(14, 0))]
        let list = MissingPhotos.list(sessions: [session("s", units: units)], forCard: "card-1")
        XCTAssertEqual(list.map { $0.fileNames[0] }, ["IMG_0002.JPG", "IMG_0001.JPG", "IMG_0003.JPG"])
    }

    func testOlderSessionsComeFirstWithoutTimes() {
        let newer = session("new", units: [jpeg("IMG_0020")], started: 20, withDates: false)
        let older = session("old", units: [jpeg("IMG_0010")], started: 10, withDates: false)
        let list = MissingPhotos.list(sessions: [newer, older], forCard: "card-1")
        XCTAssertEqual(list.map { $0.fileNames[0] }, ["IMG_0010.JPG", "IMG_0020.JPG"])
    }

    func testAnOpenCardsListingFillsInATimeTheJournalDoesNotHave() {
        let state = session("s", units: [pair("IMG_0001")], withDates: false)
        let list = MissingPhotos.list(sessions: [state], forCard: "card-1") { fileID in
            fileID.hasSuffix(".ORF") ? self.at(14, 14, 5) : self.at(14, 14, 6)
        }
        XCTAssertEqual(list.first?.captureDate, at(14, 14, 5))
    }

    func testTheJournalsTimeWinsOverTheListing() {
        let state = session("s", units: [jpeg("IMG_0001", date: at(10, 0))])
        let list = MissingPhotos.list(sessions: [state], forCard: "card-1") { _ in self.at(11, 0) }
        XCTAssertEqual(list.first?.captureDate, at(10, 0))
    }

    // MARK: What the journal keeps

    func testNamesSizesAndKindsComeFromTheJournal() throws {
        let state = session("s", units: [pair("IMG_0001", bytes: 31_000_000), jpeg("IMG_0002", bytes: nil)])
        let list = MissingPhotos.list(sessions: [state], forCard: "card-1")
        XCTAssertEqual(list[0].fileNames, ["IMG_0001.JPG", "IMG_0001.ORF"])
        XCTAssertEqual(list[0].kind, .rawAndJPEG)
        XCTAssertEqual(list[0].bytes, 31_000_000)
        XCTAssertEqual(list[1].kind, .jpegOnly)
    }

    func testRecordsWithoutSizesOrTimesStillList() {
        let state = session("s", units: [jpeg("IMG_0001")], withDates: false, withBytes: false)
        let photo = MissingPhotos.list(sessions: [state], forCard: "card-1").first
        XCTAssertNotNil(photo)
        XCTAssertNil(photo?.bytes)
        XCTAssertNil(photo?.captureDate)
    }

    func testKindClassification() {
        XCTAssertEqual(MissingPhoto.Kind.classify(fileNames: ["A.JPG", "A.ORF"]), .rawAndJPEG)
        XCTAssertEqual(MissingPhoto.Kind.classify(fileNames: ["A.ARW"]), .rawOnly)
        XCTAssertEqual(MissingPhoto.Kind.classify(fileNames: ["A.jpeg"]), .jpegOnly)
        XCTAssertEqual(MissingPhoto.Kind.classify(fileNames: ["A.MP4"]), .video)
        // A photo format the importer takes that is not one side of a RAW + JPEG pair.
        XCTAssertEqual(MissingPhoto.Kind.classify(fileNames: ["A.HSP"]), .otherPhoto)
        // The importer does not take PNG files, so one is never listed as a photo.
        XCTAssertEqual(MissingPhoto.Kind.classify(fileNames: ["A.PNG"]), .other)
        XCTAssertEqual(MissingPhoto.Kind.classify(fileNames: ["A.XYZ"]), .other)
    }

    func testSessionHeaderRoundTripsAndOldRecordsStillDecode() throws {
        let state = session("s", units: [jpeg("IMG_0001", date: at(14, 14, 5)), jpeg("IMG_0002", date: nil)])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let back = try decoder.decode(ImportSessionState.Header.self, from: encoder.encode(state.header))
        XCTAssertEqual(back, state.header)
        XCTAssertEqual(back.unitCaptureDates?.count, 2)

        var old = state.header
        old.unitCaptureDates = nil
        let oldData = try encoder.encode(old)
        XCTAssertFalse(String(decoding: oldData, as: UTF8.self).contains("unitCaptureDates"))
        XCTAssertNil(try decoder.decode(ImportSessionState.Header.self, from: oldData).unitCaptureDates)
    }

    // MARK: Names

    func testDisplayNames() {
        XCTAssertEqual(MissingPhotosFormat.displayName(["PC190123.JPG", "PC190123.ORF"]), "PC190123.ORF + .JPG")
        XCTAssertEqual(MissingPhotosFormat.displayName(["PC190123.JPG"]), "PC190123.JPG")
        XCTAssertEqual(MissingPhotosFormat.displayName(["A.JPG", "B.ORF"]), "B.ORF + A.JPG")
        XCTAssertEqual(MissingPhotosFormat.displayName([]), "")
    }

    // MARK: Sentences

    func testHeaderSingularPluralAndThousands() {
        XCTAssertEqual(MissingPhotosWording.header(count: 188, cardName: "CARD_A", locale: us), "188 photos are only on CARD_A")
        XCTAssertEqual(MissingPhotosWording.header(count: 1, cardName: "CARD_A", locale: us), "1 photo is only on CARD_A")
        XCTAssertEqual(MissingPhotosWording.header(count: 1240, cardName: "CARD_A", locale: us), "1,240 photos are only on CARD_A")
    }

    func testExplanationIsCalmAndPromisesNothing() {
        let text = MissingPhotosWording.explanation(deviceWord: "iPhone")
        XCTAssertEqual(text, "They were not copied to this iPhone. If the card was formatted, stop using it: the photos can often be recovered with a computer until new photos are written over them.")
        XCTAssertFalse(text.lowercased().contains("will be recovered"))
        XCTAssertFalse(text.contains("!"))
    }

    func testTakenLineOneDay() {
        let photos = MissingPhotos.list(sessions: [session("s", units: [jpeg("A", date: at(14, 14)), jpeg("B", date: at(15, 2))])],
                                        forCard: "card-1")
        let line = MissingPhotosWording.takenLine(MissingPhotosSummary(photos))
        XCTAssertEqual(line, "Taken between 2:14 pm and 3:02 pm on Dec 19")
    }

    func testTakenLineOnePhotoAndSeveralDays() {
        let one = MissingPhotosSummary(MissingPhotos.list(sessions: [session("s", units: [jpeg("A", date: at(9, 5))])], forCard: "card-1"))
        XCTAssertEqual(MissingPhotosWording.takenLine(one), "Taken at 9:05 am on Dec 19")
        let many = MissingPhotosSummary(MissingPhotos.list(
            sessions: [session("s", units: [jpeg("A", date: at(23, 58)), jpeg("B", date: at(0, 12, day: 1))])], forCard: "card-1"))
        XCTAssertEqual(MissingPhotosWording.takenLine(many), "Taken between Dec 19, 11:58 pm and Dec 20, 12:12 am")
    }

    func testTakenLineIsNilAndNoteSaysSoWithoutTimes() {
        let photos = MissingPhotos.list(sessions: [session("s", units: [jpeg("A"), jpeg("B")], withDates: false)], forCard: "card-1")
        let summary = MissingPhotosSummary(photos)
        XCTAssertNil(MissingPhotosWording.takenLine(summary))
        XCTAssertEqual(MissingPhotosWording.unknownTimeLine(summary, locale: us),
                       "The capture times of these photos were not recorded. They are listed in the order they were taken.")
    }

    func testNoteWhenSomeTimesAreMissing() {
        let photos = MissingPhotos.list(sessions: [session("s", units: [jpeg("A", date: at(8, 0)), jpeg("B")])], forCard: "card-1")
        let summary = MissingPhotosSummary(photos)
        XCTAssertEqual(MissingPhotosWording.unknownTimeLine(summary, locale: us), "1 photo has no capture time recorded.")
        XCTAssertEqual(MissingPhotosWording.takenLine(summary), "Taken at 8:00 am on Dec 19")
    }

    func testKindLine() {
        var units = (0..<180).map { pair(String(format: "P%04d", $0), date: at(14, 0)) }
        units += (0..<8).map { jpeg(String(format: "J%04d", $0), date: at(15, 0)) }
        let summary = MissingPhotosSummary(MissingPhotos.list(sessions: [session("s", units: units)], forCard: "card-1"))
        XCTAssertEqual(MissingPhotosWording.kindLine(summary, locale: us), "188 photos: 180 RAW + JPEG pairs, 8 JPEG only")
    }

    func testKindLineSingular() {
        let summary = MissingPhotosSummary(MissingPhotos.list(sessions: [session("s", units: [pair("P0001")])], forCard: "card-1"))
        XCTAssertEqual(MissingPhotosWording.kindLine(summary, locale: us), "1 photo: 1 RAW + JPEG pair")
    }

    func testSizeLine() {
        let units = [pair("P0001", bytes: 3_000_000_000), pair("P0002", bytes: 2_200_000_000)]
        let summary = MissingPhotosSummary(MissingPhotos.list(sessions: [session("s", units: units)], forCard: "card-1"))
        XCTAssertEqual(summary.knownBytes, 5_200_000_000)
        XCTAssertEqual(MissingPhotosWording.sizeLine(summary, locale: us), "About " + ByteCountFormatter.string(fromByteCount: 5_200_000_000, countStyle: .file))
        XCTAssertTrue(MissingPhotosWording.sizeLine(summary, locale: us).contains("GB"))
    }

    func testSizeLineWhenSomeOrAllSizesAreNotKnown() {
        func photo(_ name: String, bytes: Int64?) -> MissingPhoto {
            MissingPhoto(id: name, sessionID: "s", sourceID: "card-1", fileIDs: [name], fileNames: [name], bytes: bytes,
                         captureDate: nil, kind: .jpegOnly)
        }
        let some = MissingPhotosSummary([photo("A.JPG", bytes: 2_000_000), photo("B.JPG", bytes: nil), photo("C.JPG", bytes: nil)])
        XCTAssertEqual(some.unknownSize, 2)
        XCTAssertEqual(MissingPhotosWording.sizeLine(some, locale: us),
                       "About " + ByteCountFormatter.string(fromByteCount: 2_000_000, countStyle: .file)
                       + ", not counting 2 photos whose size is not known")
        let one = MissingPhotosSummary([photo("A.JPG", bytes: 2_000_000), photo("B.JPG", bytes: nil)])
        XCTAssertTrue(MissingPhotosWording.sizeLine(one, locale: us).hasSuffix(", not counting 1 photo whose size is not known"))
        let none = MissingPhotosSummary(MissingPhotos.list(sessions: [session("s", units: [jpeg("A"), jpeg("B")], withBytes: false)],
                                                           forCard: "card-1"))
        XCTAssertEqual(none.unknownSize, 2)
        XCTAssertEqual(MissingPhotosWording.sizeLine(none, locale: us), "Size not known")
    }

    func testRowDetailShowsSecondsAndSize() {
        let photo = MissingPhotos.list(sessions: [session("s", units: [pair("P0001", bytes: 28_400_000, date: at(14, 14, 5))])],
                                       forCard: "card-1")[0]
        XCTAssertEqual(MissingPhotosFormat.rowDetail(photo), "2:14:05 pm \u{00B7} " + ByteCountFormatter.string(fromByteCount: 28_400_000, countStyle: .file))
        let unknown = MissingPhotos.list(sessions: [session("s", units: [jpeg("A")], withDates: false, withBytes: false)], forCard: "card-1")[0]
        XCTAssertEqual(MissingPhotosFormat.rowDetail(unknown), "Time not known \u{00B7} Size not known")
    }

    // MARK: Days

    func testOneDayHasOneGroupWithoutATitle() {
        let list = MissingPhotos.list(sessions: [session("s", units: [jpeg("A", date: at(8, 0)), jpeg("B", date: at(9, 0))])], forCard: "card-1")
        let groups = MissingPhotosFormat.groups(list)
        XCTAssertEqual(groups.count, 1)
        XCTAssertNil(groups[0].title)
        XCTAssertEqual(groups[0].photos.count, 2)
    }

    func testSeveralDaysAreGroupedWithTitles() {
        let units = [jpeg("A", date: at(8, 0)), jpeg("B", date: at(9, 0)), jpeg("C", date: at(7, 30, day: 1))]
        let list = MissingPhotos.list(sessions: [session("s", units: units)], forCard: "card-1")
        let groups = MissingPhotosFormat.groups(list)
        XCTAssertEqual(groups.map(\.title), ["Saturday, Dec 19, 2026", "Sunday, Dec 20, 2026"])
        XCTAssertEqual(groups.map { $0.photos.count }, [2, 1])
    }

    // MARK: Export

    func testExportContent() {
        let units = [pair("P0001", bytes: 31_000_000, date: at(14, 14, 5)), jpeg("P0002", bytes: 5_000_000, date: at(14, 15, 0))]
        let list = MissingPhotos.list(sessions: [session("s", units: units)], forCard: "card-1")
        let text = MissingPhotosExport.text(photos: list, cardName: "CARD_A")
        XCTAssertEqual(text, """
        # 2 photos are only on CARD_A and were not copied.
        # Recovered files usually lose their names. Match them by capture time and size.
        # Times are the camera's clock, with no time zone. Size is in bytes: all files of a photo together.
        name,capture_time,size_bytes,kind
        P0001.JPG + P0001.ORF,2026-12-19T14:14:05,31000000,RAW + JPEG
        P0002.JPG,2026-12-19T14:15:00,5000000,JPEG

        """)
        XCTAssertTrue(text.contains("Recovered files usually lose their names. Match them by capture time and size."))
    }

    func testExportLeavesUnknownTimeAndSizeEmpty() {
        let list = MissingPhotos.list(sessions: [session("s", units: [jpeg("P0001")], withDates: false, withBytes: false)], forCard: "card-1")
        let text = MissingPhotosExport.text(photos: list, cardName: "CARD_A")
        XCTAssertTrue(text.contains("\nP0001.JPG,,,JPEG\n"), text)
        XCTAssertTrue(text.hasPrefix("# 1 photo is only on CARD_A and was not copied."))
    }

    func testExportEscaping() {
        XCTAssertEqual(MissingPhotosExport.field("plain.jpg"), "plain.jpg")
        XCTAssertEqual(MissingPhotosExport.field("a,b.jpg"), "\"a,b.jpg\"")
        XCTAssertEqual(MissingPhotosExport.field("say \"hi\".jpg"), "\"say \"\"hi\"\".jpg\"")
        XCTAssertEqual(MissingPhotosExport.field("two\nlines.jpg"), "\"two\nlines.jpg\"")
        XCTAssertEqual(MissingPhotosExport.field("=SUM(A1).jpg"), "'=SUM(A1).jpg")
        XCTAssertEqual(MissingPhotosExport.field("@home.jpg"), "'@home.jpg")
    }

    func testExportKeepsACardNameWithLineBreaksOnOneLine() {
        let text = MissingPhotosExport.text(photos: [], cardName: "BAD\nNAME")
        XCTAssertTrue(text.hasPrefix("# 0 photos are only on BAD NAME"), text)
        XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.hasPrefix("#") }.count, 3)
    }

    func testFileNameIsSafe() {
        XCTAssertEqual(MissingPhotosExport.fileName(cardName: "CARD_A"), "Missing photos from CARD_A.csv")
        XCTAssertEqual(MissingPhotosExport.fileName(cardName: "A/B:C"), "Missing photos from A B C.csv")
        XCTAssertEqual(MissingPhotosExport.fileName(cardName: "  "), "Missing photos from card.csv")
        XCTAssertEqual(MissingPhotosExport.fileName(cardName: "../x"), "Missing photos from x.csv")
        XCTAssertLessThanOrEqual(MissingPhotosExport.fileName(cardName: String(repeating: "N", count: 200)).count, 84)
    }

    // MARK: Saved list when the session is discarded

    func testSavedListIsWrittenAsFileContentOnly() throws {
        let list = MissingPhotos.list(sessions: [session("s", units: [pair("P0001", date: at(14, 14, 5))])], forCard: "card-1")
        let folder = directory.appendingPathComponent("Recovered imports", isDirectory: true)
        let url = try MissingPhotosExport.save(photos: list, cardName: "CARD_A", into: folder)
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "Recovered imports")
        XCTAssertEqual(url.lastPathComponent, "Missing photos from CARD_A.csv")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), MissingPhotosExport.text(photos: list, cardName: "CARD_A"))
    }

    func testSavingNeverReplacesAnEarlierList() throws {
        let list = MissingPhotos.list(sessions: [session("s", units: [jpeg("P0001")])], forCard: "card-1")
        let first = try MissingPhotosExport.save(photos: list, cardName: "CARD_A", into: directory)
        let second = try MissingPhotosExport.save(photos: [], cardName: "CARD_A", into: directory)
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(try String(contentsOf: first, encoding: .utf8).contains("P0001.JPG"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }

    func testDiscardConfirmationSaysTheListIsSaved() {
        let state = session("s", units: [jpeg("P0001"), jpeg("P0002")])
        let message = ImportSessionWording.discardMessage(state)
        XCTAssertTrue(message.contains("2 photos are only on CARD_A"), message)
        XCTAssertTrue(message.contains("A list of them is saved in Files."), message)
    }

    func testDiscardConfirmationSaysNothingWhenNothingIsOnlyOnTheCard() {
        var state = session("s", units: [jpeg("P0001")])
        state.apply(.init(unitID: unitID(["P0001.JPG"]), status: .staged(stagedRecord(["P0001.JPG"]))))
        XCTAssertFalse(ImportSessionWording.discardMessage(state).contains("A list of them"))
    }

    // MARK: Empty state

    func testNothingMissingGivesAnEmptyList() {
        var state = session("s", units: [jpeg("P0001")])
        state.apply(.init(unitID: unitID(["P0001.JPG"]), status: .done(assetIdentifier: "a")))
        let list = MissingPhotos.list(sessions: [state], forCard: "card-1")
        XCTAssertTrue(list.isEmpty)
        let content = MissingPhotosContent(photos: list, cardName: "CARD_A")
        XCTAssertEqual(content.summary.count, 0)
        XCTAssertTrue(content.groups.isEmpty)
        XCTAssertEqual(MissingPhotosWording.emptyTitle, "No photos are missing")
        XCTAssertFalse(MissingPhotosExport.text(photos: list, cardName: "CARD_A").contains("P0001"))
    }

    func testTheListMatchesTheCardRemovalVerdict() {
        let units = (0..<12).map { jpeg(String(format: "IMG_%04d", $0)) }
        var state = session("s", units: units)
        for index in 0..<5 { state.apply(.init(unitID: unitID(units[index].names), status: .done(assetIdentifier: "x"))) }
        XCTAssertEqual(MissingPhotos.list(sessions: [state], forCard: "card-1").count,
                       CardRemovalSafety.verdict(sessions: [state], forCard: "card-1").count)
    }
}
