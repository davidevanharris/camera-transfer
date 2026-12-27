import XCTest
@testable import CameraTransfer

/// What a results document holds (and must never hold), the file format and its versions. Synthetic data.
final class ResultsPrivacyTests: XCTestCase {
    private var devices: [SimulatedDevice] = []

    override func tearDown() {
        devices.forEach { $0.remove() }
        devices = []
        super.tearDown()
    }

    private func device(_ name: String) -> SimulatedDevice {
        let made = SimulatedDevice(name)
        devices.append(made)
        return made
    }

    /// A device with marks, analyses, a Best Photos day and a past cull of a day, all on synthetic names.
    private func busyDevice() -> SimulatedDevice {
        let a = device("install-a")
        let names = (1...20).map(ResultsSamples.file)
        a.mark(.keep, Array(names.prefix(10)))
        a.mark(.reject, Array(names.suffix(10)))
        for id in names { a.cache.store(ResultsSamples.analysis(), forKey: id.rawValue) }
        a.photos.shared = ["LOCAL-A-1/L0/001": "SHARED-1", "LOCAL-A-2/L0/001": "SHARED-2"]
        a.mark(.keep, [.photosAsset("LOCAL-A-1/L0/001")])
        a.cache.store(ResultsSamples.analysis(), forKey: "P2|LOCAL-A-1/L0/001")
        let day = BestDayKey(text: "2026-12-20")!
        a.bestDays.saveRecord(BestDayRecord(day: day, ranAt: Date(timeIntervalSince1970: 1_800_000_000), analysisVersion: 7,
                                            photoCount: 40, picks: [CullContentID(rawValue: "P|LOCAL-A-2/L0/001")]),
                              queue: BestDayQueue())
        a.sessions.upsert(CullSessionRecord(id: "photos|day|2026-12-20", kind: .photos, photosScope: .day(day.date()),
                                            title: "Dec 20, 2026", firstDate: day.date(), lastDate: day.date(), photoCount: 40,
                                            analysisVersion: 7, lastOpened: Date(timeIntervalSince1970: 1_800_000_100)))
        a.sessions.upsert(CullSessionRecord(id: "folder|VOLUME-SECRET|/DCIM", kind: .folder, title: "SECRET_CARD_NAME",
                                            photoCount: 5, analysisVersion: 7, lastOpened: Date()))
        a.sessions.upsert(CullSessionRecord(id: "photos|album|ALBUM-ID", kind: .photos,
                                            photosScope: .album(localIdentifier: "ALBUM-ID", title: "Secret Album Name"),
                                            title: "Secret Album Name", photoCount: 5, analysisVersion: 7, lastOpened: Date()))
        return a
    }

    func testNoFileNameOrLocalIdentifierAppearsInTheEncodedBytes() throws {
        let a = busyDevice()
        let document = a.export()
        XCTAssertEqual(document.decisions.count, 21)
        XCTAssertEqual(document.analyses.count, 21)
        XCTAssertEqual(document.bestDays.count, 1)
        XCTAssertEqual(document.sessions.count, 1, "only the Photos day: cards and albums stay on the device")

        let json = try ResultsFileCodec.encodeJSON(document)
        let file = try ResultsFileCodec.encode(document)
        let inflated = try (file.dropFirst(ResultsFileCodec.magic.count) as NSData).decompressed(using: .lzfse) as Data
        for bytes in [json, inflated] {
            let text = String(decoding: bytes, as: UTF8.self)
            for forbidden in ["SAMPLE_", ".JPG", "JPG", "F|", "P|", "P2|", "LOCAL-A", "SHARED-", "SECRET", "VOLUME", "ALBUM",
                              "Secret Album", "1790000", "4000001", "install-a-name"] {
                XCTAssertFalse(text.contains(forbidden), "\(forbidden) must not be in the document")
            }
        }
        // Every photo key is a hash.
        for key in document.decisions.keys { XCTAssertTrue(ResultsPhotoKey.isKey(key), key) }
        for slot in document.analyses.keys { XCTAssertTrue(ResultsPhotoKey.isKey(ResultsAnalysisEntry.photo(ofSlot: slot)), slot) }
    }

    func testPhotoKeysAreOneWayAndTheSameOnEveryDevice() {
        let id = ResultsSamples.file(1)
        XCTAssertEqual(ResultsPhotoKey.file(id), ResultsPhotoKey.file(CullContentID(rawValue: id.rawValue)))
        XCTAssertNotEqual(ResultsPhotoKey.file(id), ResultsPhotoKey.file(ResultsSamples.file(2)))
        XCTAssertNil(ResultsPhotoKey.file(.photosAsset("LOCAL")), "a Photos local identifier differs per device: never used")
        XCTAssertEqual(ResultsPhotoKey.photos(sharedIdentifier: "S")?.count, 33)
        XCTAssertFalse(ResultsPhotoKey.file(id)!.contains("SAMPLE"))
    }

    func testAnalysesThatSawPeopleAreNotShared() {
        var person = ResultsSamples.analysis()
        person.faceCount = 2
        XCTAssertNil(ResultsAnalysisCodec.shareable(person))
        var body = ResultsSamples.analysis()
        body.humanBodies = [CullBody(box: NormRect(x: 0.1, y: 0.1, width: 0.3, height: 0.6), confidence: 0.9)]
        XCTAssertNil(ResultsAnalysisCodec.shareable(body))
        var kind = ResultsSamples.analysis()
        kind.kind = SubjectKindEvidence(kind: .person, confidence: 0.9, source: .face)
        XCTAssertNil(ResultsAnalysisCodec.shareable(kind))
        let bird = ResultsAnalysisCodec.shareable(ResultsSamples.analysis())
        XCTAssertNotNil(bird)
        XCTAssertNil(bird?.assessorMillis, "timing details stay on the device")
    }

    func testRoundTripThroughTheFileFormat() throws {
        let document = busyDevice().export()
        let decoded = try ResultsFileCodec.decode(try ResultsFileCodec.encode(document))
        XCTAssertEqual(decoded, document)
        XCTAssertEqual(try ResultsFileCodec.decode(try ResultsFileCodec.encodeJSON(document)), document, "plain JSON is read too")
        // The analysis inside comes back as the same result.
        let entry = try XCTUnwrap(decoded.analyses.values.first)
        XCTAssertEqual(ResultsAnalysisCodec.decode(entry.json)?.subjectSharpness, 0.42)
    }

    func testANewerFormatIsIgnoredAndOddBytesNeverCrash() throws {
        let newer = Data(#"{"format":"photo-super-app.results","version":99,"device":"x","decisions":{}}"#.utf8)
        XCTAssertThrowsError(try ResultsFileCodec.decode(newer)) { error in
            XCTAssertEqual(error as? ResultsFileCodec.ReadError, .newerVersion(99))
        }
        let garbage: [Data] = [Data(), Data("{}".utf8), Data("not json".utf8), ResultsFileCodec.magic + Data([1, 2, 3]),
                               Data(#"{"format":"other","version":1}"#.utf8), Data((0..<500).map { UInt8($0 % 256) })]
        for data in garbage {
            XCTAssertThrowsError(try ResultsFileCodec.decode(data)) { error in
                XCTAssertEqual(error as? ResultsFileCodec.ReadError, .unreadable)
            }
        }
    }

    func testUnknownFieldsAndMissingSectionsAreFine() throws {
        let key = ResultsPhotoKey.file(ResultsSamples.file(3))!
        let text = """
        {"format":"photo-super-app.results","version":1,"device":"d","futureThing":{"a":1},
         "decisions":{"\(key)":{"decision":"keep","at":5,"by":"d","futureField":true},"not-a-hash":{"decision":"keep","at":5,"by":"d"}}}
        """
        let document = try ResultsFileCodec.decode(Data(text.utf8))
        XCTAssertEqual(document.decisions.count, 1, "a key that is not a hash is dropped")
        XCTAssertEqual(document.decisions[key]?.known, .keep)
        XCTAssertTrue(document.analyses.isEmpty)
    }

    func testForbiddenCloudTokensAppearOnlyInTheICloudTransport() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let tokens = ["import CloudKit", "CKContainer", "NSUbiquitous", "ubiquityIdentityToken", "forUbiquityContainerIdentifier"]
        let sync = root.appendingPathComponent("CameraTransfer/Core/Sync")
        let files = try FileManager.default.contentsOfDirectory(at: sync, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 5)
        for url in files where url.lastPathComponent != "ResultsSyncICloudTransport.swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            for token in tokens { XCTAssertFalse(text.contains(token), "\(token) in \(url.lastPathComponent)") }
            XCTAssertFalse(text.contains("URLSession"), url.lastPathComponent)
            XCTAssertFalse(text.contains("http"), url.lastPathComponent)
        }
    }
}
