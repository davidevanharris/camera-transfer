import XCTest
@testable import CameraTransfer

final class RawPairingTests: XCTestCase {

    // MARK: Helpers

    /// 2026-03-05 14:22:01 (camera clock, stored as UTC) plus `offset` seconds.
    private func time(day: Int = 5, month: Int = 3, offset: TimeInterval = 0, approximate: Bool = false) -> CaptureTime {
        var components = DateComponents()
        components.year = 2026
        components.month = month
        components.day = day
        components.hour = 14
        components.minute = 22
        components.second = 1
        let date = RawPairing.utcCalendar.date(from: components)!.addingTimeInterval(offset)
        return CaptureTime(date: date, isApproximate: approximate)
    }

    private func link(_ filename: String, _ captureTime: CaptureTime?, id: String? = nil,
                      state: PhotoLinkState = .jpegOnly, asset: String? = nil) -> PhotoLink {
        PhotoLink(id: id ?? UUID().uuidString,
                  localIdentifier: asset ?? "asset-\(filename)-\(UUID().uuidString)",
                  camera: .olympus,
                  originalFilename: filename,
                  captureTime: captureTime,
                  state: state,
                  createdWithReadWrite: true)
    }

    private func raw(_ filename: String, _ captureTime: CaptureTime?, sibling: String? = nil, folder: String = "/card/DCIM/100OMSYS") -> RawCandidate {
        let url = URL(fileURLWithPath: folder).appendingPathComponent(filename)
        return RawCandidate(id: url.path,
                            source: .file(url),
                            sibling: sibling.map { RawSourceRef.file(URL(fileURLWithPath: folder).appendingPathComponent($0)) },
                            captureTime: captureTime,
                            camera: RawPairing.camera(forRAWFilename: filename),
                            size: 1000)
    }

    private func pairMode(importUnmatched: Bool = true) -> RawPairingOptions {
        RawPairingOptions(mode: .pairInPhotos, importUnmatched: importUnmatched)
    }

    private func available(_ links: [PhotoLink]) -> [String: TrackedAssetStatus] {
        Dictionary(uniqueKeysWithValues: links.map { ($0.localIdentifier, TrackedAssetStatus.available) })
    }

    // MARK: Stems and classification

    func testStemNormalisation() {
        XCTAssertEqual(RawPairing.stem(of: "p1010001.orf"), "P1010001")
        XCTAssertEqual(RawPairing.stem(of: "/DCIM/100OMSYS/P1010001.ORF"), "P1010001")
        XCTAssertEqual(RawPairing.stem(of: "R0000001.JPG"), "R0000001")
        XCTAssertEqual(RawPairing.stem(of: "DSC00001.ARW"), "DSC00001")
        XCTAssertEqual(RawPairing.stem(of: "my.photo.dng"), "MY.PHOTO")
        XCTAssertEqual(RawPairing.stem(of: " dsc00002.hif"), "DSC00002")
        XCTAssertEqual(RawPairing.stem(of: "README"), "README")
        XCTAssertEqual(RawPairing.stem(of: "P1010001.ORF"), RawPairing.stem(of: "p1010001.jpg"))
    }

    func testFileRoleClassification() {
        for name in ["P1.ORF", "p1.ori", "R1.DNG", "DSC1.arw", "X.RAF", "Y.cr3", "Z.NEF", "W.rw2"] {
            XCTAssertEqual(RawPairing.role(of: name), .raw, name)
            XCTAssertEqual(FileKind.classify(filename: name), .raw, name)
        }
        for name in ["P1.JPG", "p1.jpeg", "DSC1.HIF", "img.heic"] {
            XCTAssertEqual(RawPairing.role(of: name), .jpeg, name)
        }
        for name in ["C0001.MP4", "R1.MOV", "notes.txt", "README", "x.xmp"] {
            XCTAssertEqual(RawPairing.role(of: name), .other, name)
        }
        XCTAssertEqual(RawPairing.camera(forRAWFilename: "P1.ORI"), .olympus)
        XCTAssertEqual(RawPairing.camera(forRAWFilename: "R1.dng"), .ricoh)
        XCTAssertEqual(RawPairing.camera(forRAWFilename: "D1.ARW"), .sony)
        XCTAssertNil(RawPairing.camera(forRAWFilename: "X.NEF"))
    }

    // MARK: Capture times

    func testEXIFDateParsingIsNaiveUTC() {
        let date = CaptureTimeReader.parseEXIF("2026:03:05 14:22:01")
        XCTAssertEqual(date, time().date)
        XCTAssertEqual(CaptureTimeReader.parseEXIF("2026:03:05 14:22:01\0"), time().date)
        XCTAssertNil(CaptureTimeReader.parseEXIF("    :  :     :  :  "))
        XCTAssertNil(CaptureTimeReader.parseEXIF("garbage"))
    }

    func testCameraClockConversion() {
        let zone = TimeZone(secondsFromGMT: 3600)!
        let instant = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(CaptureTimeReader.cameraClock(fromLocal: instant, timeZone: zone), instant.addingTimeInterval(3600))
    }

    func testTimeTolerance() {
        XCTAssertTrue(RawPairing.timesMatch(time(), time(offset: 3)))
        XCTAssertTrue(RawPairing.timesMatch(time(offset: -3), time()))
        XCTAssertFalse(RawPairing.timesMatch(time(), time(offset: 4)))
        XCTAssertTrue(RawPairing.timesMatch(time(), time(offset: 10), tolerance: 10))
        // Unknown on either side: never a match (safety review finding 6).
        XCTAssertFalse(RawPairing.timesMatch(nil, time()))
        XCTAssertFalse(RawPairing.timesMatch(time(), nil))
        // Approximate: within two minutes, also across a whole-hour time-zone offset; never by day only.
        XCTAssertTrue(RawPairing.timesMatch(time(offset: 3600, approximate: true), time()))
        XCTAssertTrue(RawPairing.timesMatch(time(offset: 90, approximate: true), time()))
        XCTAssertFalse(RawPairing.timesMatch(time(offset: 5000, approximate: true), time()))
        XCTAssertFalse(RawPairing.timesMatch(time(day: 6, approximate: true), time()))
    }

    // MARK: Matching

    func testMatchWithinToleranceSwaps() {
        let field = link("P1010001.JPG", time())
        let plan = RawPairingPlanner.plan(raws: [raw("P1010001.ORF", time(offset: 2))],
                                          links: [field], status: available([field]), options: pairMode())
        XCTAssertEqual(plan.entries.first?.action, .swap(field))
    }

    func testOutsideToleranceIsNotMatched() {
        let field = link("P1010001.JPG", time())
        let plan = RawPairingPlanner.plan(raws: [raw("P1010001.ORF", time(offset: 30))],
                                          links: [field], status: available([field]), options: pairMode())
        XCTAssertEqual(plan.entries.first?.action, .importNew)
    }

    func testWrapAroundSameStemDifferentDayPicksTheRightPhoto() {
        // The counter wrapped at 9999: two different shots called P1010001.
        let january = link("P1010001.JPG", time(day: 1, month: 1))
        let march = link("P1010001.JPG", time())
        let plan = RawPairingPlanner.plan(raws: [raw("P1010001.ORF", time(offset: 1))],
                                          links: [january, march],
                                          status: available([january, march]), options: pairMode())
        XCTAssertEqual(plan.entries.first?.action, .swap(march))
    }

    func testWrapAroundWithoutMatchingDayIsNew() {
        let january = link("P1010001.JPG", time(day: 1, month: 1))
        let plan = RawPairingPlanner.plan(raws: [raw("P1010001.ORF", time())],
                                          links: [january], status: available([january]), options: pairMode())
        XCTAssertEqual(plan.entries.first?.action, .importNew)
    }

    func testApproximateTimeNeedsTheSameTimeNotJustTheSameDay() {
        let field = link("P1010001.JPG", time())
        let close = RawPairingPlanner.plan(raws: [raw("P1010001.ORF", time(offset: 3600 + 40, approximate: true))],
                                           links: [field], status: available([field]), options: pairMode())
        XCTAssertEqual(close.entries.first?.action, .swap(field))
        let sameDay = RawPairingPlanner.plan(raws: [raw("P1010001.ORF", time(offset: 5000, approximate: true))],
                                             links: [field], status: available([field]), options: pairMode())
        XCTAssertEqual(sameDay.entries.first?.action, .importNew, "same day is not the same shot")
        let otherDay = RawPairingPlanner.plan(raws: [raw("P1010001.ORF", time(day: 9, approximate: true))],
                                              links: [field], status: available([field]), options: pairMode())
        XCTAssertEqual(otherDay.entries.first?.action, .importNew)
    }

    func testUnknownTimeIsLeftAloneNeverSwapped() {
        let field = link("P1010042.JPG", nil)
        let plan = RawPairingPlanner.plan(raws: [raw("P1010042.ORF", time())],
                                          links: [field], status: available([field]), options: pairMode())
        XCTAssertEqual(plan.entries.first?.action.kind, .ambiguous, "a missing time never matches, and is never imported twice")
    }

    // MARK: Plan entry kinds

    func testPlanKinds() {
        let swapLink = link("A.JPG", time())
        let editedLink = link("B.JPG", time())
        let pairedLink = link("C.JPG", time(), state: .paired)
        let dup1 = link("D.JPG", time())
        let dup2 = link("D.JPG", time(offset: 1))
        let deletedLink = link("E.JPG", time())  // Photos reported its deletion
        var addOnlyLink = link("F.JPG", time())  // created add-only, not found
        addOnlyLink.createdWithReadWrite = false
        let links = [swapLink, editedLink, pairedLink, dup1, dup2, deletedLink, addOnlyLink]
        let status: [String: TrackedAssetStatus] = [
            swapLink.localIdentifier: .available,
            editedLink.localIdentifier: .edited,
            pairedLink.localIdentifier: .available,
            dup1.localIdentifier: .available,
            dup2.localIdentifier: .available,
            deletedLink.localIdentifier: .deleted
            // addOnlyLink: absent from the map -> not found
        ]
        let raws = ["A", "B", "C", "D", "E", "F", "G"].map { raw("\($0).ORF", time()) }
        let plan = RawPairingPlanner.plan(raws: raws, links: links, status: status, options: pairMode())
        let actions = plan.entries.map(\.action)
        XCTAssertEqual(actions[0], .swap(swapLink))
        XCTAssertEqual(actions[1], .skipEdited(editedLink))
        XCTAssertEqual(actions[2], .alreadyPaired(pairedLink))
        XCTAssertEqual(actions[3].kind, .ambiguous)
        XCTAssertEqual(actions[4], .skipDeletedByUser(deletedLink))
        XCTAssertEqual(actions[5].kind, .storeInApp)
        XCTAssertEqual(actions[5].link, addOnlyLink)
        XCTAssertEqual(actions[6], .importNew)
        XCTAssertEqual(plan.count(of: .swap), 1)
        XCTAssertEqual(plan.count(of: .deletedByUser), 1)
        XCTAssertEqual(plan.count(of: .importNew), 1)
        XCTAssertEqual(plan.actionableCount, 4)

        // "Also import RAWs that have no field JPEG" only affects RAWs that never had one.
        let noImport = RawPairingPlanner.plan(raws: raws, links: links, status: status, options: pairMode(importUnmatched: false))
        XCTAssertEqual(noImport.entries[6].action, .notImported)
        XCTAssertEqual(noImport.entries[4].action, .skipDeletedByUser(deletedLink))
    }

    func testDeletedJPEGIsSkippedRegardlessOfImportSetting() {
        let deleted = link("P8.JPG", time())
        for importUnmatched in [true, false] {
            let plan = RawPairingPlanner.plan(raws: [raw("P8.ORF", time(), sibling: "P8.JPG")], links: [deleted],
                                              status: [deleted.localIdentifier: .deleted],
                                              options: pairMode(importUnmatched: importUnmatched))
            XCTAssertEqual(plan.entries[0].action, .skipDeletedByUser(deleted))
            XCTAssertEqual(plan.actionableCount, 0, "nothing is imported or stored")
        }
    }

    func testRecordedDeletionIsSkippedInLaterRunsInEveryMode() {
        let deleted = link("P9.JPG", time(), state: .deletedByUser)
        for mode in [RawPairingMode.pairInPhotos, .storeInApp] {
            let plan = RawPairingPlanner.plan(raws: [raw("P9.ORF", time())], links: [deleted], status: [:],
                                              options: RawPairingOptions(mode: mode, importUnmatched: true))
            XCTAssertEqual(plan.entries[0].action, .skipDeletedByUser(deleted))
        }
    }

    func testFinding7InvisibleIsNotDeletedEvenWhenCreatedWithReadWrite() {
        // Limited selection edited, or Full access turned into Limited: the photo is merely invisible.
        let field = link("P11.JPG", time())
        XCTAssertTrue(field.createdWithReadWrite)
        let plan = RawPairingPlanner.plan(raws: [raw("P11.ORF", time(), sibling: "P11.JPG")], links: [field],
                                          status: [field.localIdentifier: .notFound], options: pairMode())
        XCTAssertEqual(plan.entries[0].action.kind, .storeInApp, "the RAW is kept, never dropped for good")
        XCTAssertEqual(plan.count(of: .deletedByUser), 0)
    }

    func testNotFoundAddOnlyPhotoIsStoredNotSkipped() {
        var addOnly = link("P10.JPG", time())
        addOnly.createdWithReadWrite = false
        let plan = RawPairingPlanner.plan(raws: [raw("P10.ORF", time())], links: [addOnly],
                                          status: [addOnly.localIdentifier: .notFound], options: pairMode())
        XCTAssertEqual(plan.entries[0].action.kind, .storeInApp)
    }

    func testStoreInAppModeNeverSwaps() {
        let field = link("A.JPG", time())
        let stored = link("B.JPG", time(), state: .rawStoredSeparately)
        let options = RawPairingOptions(mode: .storeInApp, importUnmatched: true)
        let plan = RawPairingPlanner.plan(raws: [raw("A.ORF", time()), raw("B.ORF", time()), raw("C.ORF", time())],
                                          links: [field, stored], status: available([field, stored]), options: options)
        XCTAssertEqual(plan.entries[0].action.kind, .storeInApp)
        XCTAssertEqual(plan.entries[0].action.link, field)
        XCTAssertEqual(plan.entries[1].action, .alreadyPaired(stored))
        // Adding a brand-new item only needs add-only access.
        XCTAssertEqual(plan.entries[2].action, .importNew)
    }

    func testEditedLinkThatWasRevertedIsSwapped() {
        let field = link("A.JPG", time(), state: .skippedEdited)
        let plan = RawPairingPlanner.plan(raws: [raw("A.ORF", time())], links: [field],
                                          status: available([field]), options: pairMode())
        XCTAssertEqual(plan.entries[0].action, .swap(field))
    }

    func testORFPreferredOverORIForTheSamePhoto() {
        let field = link("P5.JPG", time())
        let plan = RawPairingPlanner.plan(raws: [raw("P5.ORI", time()), raw("P5.ORF", time())],
                                          links: [field], status: available([field]), options: pairMode())
        XCTAssertEqual(plan.entries[1].action, .swap(field))
        XCTAssertEqual(plan.entries[0].action.kind, .storeInApp)
    }

    func testDuplicateRAWForOnePhotoIsAmbiguous() {
        let field = link("P6.JPG", time())
        let plan = RawPairingPlanner.plan(raws: [raw("P6.ORF", time(), folder: "/a"), raw("P6.ORF", time(), folder: "/b")],
                                          links: [field], status: available([field]), options: pairMode())
        XCTAssertEqual(plan.entries.filter { $0.action == .swap(field) }.count, 1)
        XCTAssertEqual(plan.count(of: .ambiguous), 1)
    }

    func testUnmatchedDuplicatesImportedOnce() {
        let plan = RawPairingPlanner.plan(raws: [raw("N1.DNG", time(), folder: "/a"), raw("N1.DNG", time(), sibling: "N1.JPG", folder: "/b")],
                                          links: [], status: [:], options: pairMode())
        XCTAssertEqual(plan.count(of: .importNew), 1)
        // The copy with a sibling JPEG is preferred.
        XCTAssertEqual(plan.entries[1].action, .importNew)
        XCTAssertEqual(plan.count(of: .ambiguous), 1)
    }

    // MARK: Scanning

    func testRecursiveScanFindsRAWsAndSiblings() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = [
            "DCIM/100OMSYS/P1.ORF", "DCIM/100OMSYS/P1.JPG",
            "DCIM/100OMSYS/P2.ORF", "DCIM/100OMSYS/P2.ORI",
            "DCIM/101RICOH/R1.DNG", "DCIM/101RICOH/R1.hif", "DCIM/101RICOH/R1.jpg",
            "DCIM/102MSDCF/deep/D1.arw",
            "DCIM/100OMSYS/.hidden.ORF", "DCIM/notes.txt", "MISC/V1.MOV",
            "Other/P1.JPG"
        ]
        for path in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        var reported = 0
        let result = try RawFolderScanner.scan(root: root, readTime: { _ in nil }, progress: { reported = $0 })
        let names = result.raws.map(\.filename).sorted()
        XCTAssertEqual(names, ["D1.arw", "P1.ORF", "P2.ORF", "P2.ORI", "R1.DNG"])
        XCTAssertEqual(result.jpegCount, 4)
        XCTAssertEqual(reported, result.scannedFiles)
        let byName = Dictionary(uniqueKeysWithValues: result.raws.map { ($0.filename, $0) })
        XCTAssertEqual(byName["P1.ORF"]?.sibling?.filename, "P1.JPG")
        XCTAssertNil(byName["P2.ORF"]?.sibling)
        XCTAssertEqual(byName["R1.DNG"]?.sibling?.filename, "R1.jpg", "JPEG preferred over HEIF")
        XCTAssertEqual(byName["R1.DNG"]?.camera, .ricoh)
        XCTAssertEqual(byName["P1.ORF"]?.stem, "P1")
        XCTAssertEqual(byName["P1.ORF"]?.size, 1)
        if case .file(let url)? = byName["P1.ORF"]?.sibling {
            XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "100OMSYS", "sibling must be in the same folder")
        } else {
            XCTFail("sibling should be a file")
        }
    }

    func testScanReadsFileDateAsApproximate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not an image".utf8).write(to: root.appendingPathComponent("X1.DNG"))
        let result = try RawFolderScanner.scan(root: root)
        XCTAssertEqual(result.raws.count, 1)
        XCTAssertEqual(result.raws.first?.captureTime?.isApproximate, true)
    }

    func testScanCanBeCancelled() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent("X1.DNG"))
        XCTAssertThrowsError(try RawFolderScanner.scan(root: root, readTime: { _ in nil }, isCancelled: { true }))
    }

    func testCameraListingCandidates() {
        let photos = [
            RemotePhoto(folder: "100RICOH", filename: "R0000001.JPG", date: Date(timeIntervalSince1970: 1_000_000), storage: "sd1"),
            RemotePhoto(folder: "100RICOH", filename: "R0000001.DNG", date: Date(timeIntervalSince1970: 1_000_000), storage: "sd1"),
            RemotePhoto(folder: "100RICOH", filename: "R0000001.DNG", storage: "in"),
            RemotePhoto(folder: "100RICOH", filename: "R0000002.MOV", storage: "sd1")
        ]
        let candidates = RawFolderScanner.candidates(fromCameraListing: photos, camera: .ricoh)
        XCTAssertEqual(candidates.count, 2)
        let sd = candidates.first { $0.id.contains("sd1") }
        XCTAssertEqual(sd?.sibling?.filename, "R0000001.JPG")
        XCTAssertEqual(sd?.captureTime?.isApproximate, true)
        let internalMemory = candidates.first { $0.id.contains("in/") }
        XCTAssertNil(internalMemory?.sibling, "siblings must come from the same storage")
        XCTAssertNil(internalMemory?.captureTime)
    }
}

extension RawPairingTests {
    func testMissingRecordsAreNotMatchedAgain() {
        let gone = PhotoLink(localIdentifier: "gone", camera: .olympus, originalFilename: "P7.JPG",
                             captureTime: nil, state: .missing, createdWithReadWrite: true)
        let readded = PhotoLink(localIdentifier: "new", camera: .olympus, originalFilename: "P7.JPG",
                                captureTime: nil, state: .paired, createdWithReadWrite: true)
        let candidate = RawCandidate(id: "/c/P7.ORF", source: .file(URL(fileURLWithPath: "/c/P7.ORF")), sibling: nil,
                                     captureTime: nil, camera: .olympus, size: nil)
        let plan = RawPairingPlanner.plan(raws: [candidate], links: [gone, readded], status: [:],
                                          options: RawPairingOptions(mode: .pairInPhotos))
        // Without capture times it can't be confirmed as the re-added photo: left alone, not imported again.
        XCTAssertEqual(plan.entries.first?.action.kind, .ambiguous)
        XCTAssertEqual(plan.actionableCount, 0)
    }
}
