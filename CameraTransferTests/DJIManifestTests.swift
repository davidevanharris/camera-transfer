import XCTest
@testable import CameraTransfer

/// Media-list decoding against real captures (see DJIFixtures), paging, and HTTP paths.
final class DJIManifestTests: XCTestCase {

    private func bytes(_ hex: String) -> [UInt8] {
        DJIBytes.bytes(hex: hex) ?? []
    }

    func testAction6CardListDecodes() {
        let manifest = bytes(DJIFixtures.oa6SD3)
        XCTAssertEqual(manifest.count, 952)
        let records = DJIManifest.decode(manifest)
        XCTAssertEqual(records.map(\.filename), ["DJI_20260817070219_0003_D.JPG",
                                                 "DJI_20260817070126_0002_D.MP4",
                                                 "DJI_20260817070048_0001_D.MP4"])
        XCTAssertEqual(records.map(\.handle), [0x0010_00C0, 0x0010_0080, 0x0010_0040])
        XCTAssertEqual(records.map(\.size), [2_408_448, 127_391_571, 42_051_246])
        XCTAssertEqual(records.map(\.typeCode), [0x00, 0x03, 0x03])
        XCTAssertEqual(records[1].durationSeconds, 10)
        XCTAssertEqual(records[0].folder, "DCIM/DJI_001")
        XCTAssertEqual(records[0].mediaPath, "DCIM/DJI_001/DJI_20260817070219_0003_D.JPG")
        XCTAssertEqual(records[0].thumbPath, "MISC/THM/DJI_001/DJI_20260817070219_0003_D")
        XCTAssertEqual(DJIManifest.declaredCount(manifest), 3)
        XCTAssertTrue(DJIManifest.hasEndMarker(manifest))
    }

    func testAction6InternalListDecodes() {
        let records = DJIManifest.decode(bytes(DJIFixtures.oa6Internal2))
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(Set(records.map(\.filename)), ["DJI_20260817070312_0001_D.MP4", "DJI_20260817070335_0002_D.JPG"])
        let byName = Dictionary(uniqueKeysWithValues: records.map { ($0.filename, $0) })
        XCTAssertEqual(byName["DJI_20260817070312_0001_D.MP4"]?.handle, 0x4010_0040)
        XCTAssertEqual(byName["DJI_20260817070312_0001_D.MP4"]?.size, 39_513_171)
        XCTAssertEqual(byName["DJI_20260817070335_0002_D.JPG"]?.handle, 0x4010_0080)
        XCTAssertEqual(byName["DJI_20260817070335_0002_D.JPG"]?.size, 2_834_432)
    }

    func testFATDate() {
        // The Action 6 card JPEG's mtime 0x5D113849 = 2026-08-17 07:02:18 (camera clock).
        let utc = TimeZone(identifier: "UTC")!
        let date = DJIManifest.date(fromFAT: 0x5D11_3849, timeZone: utc)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date!)
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second], [2026, 8, 17, 7, 2, 18])
        XCTAssertNil(DJIManifest.date(fromFAT: 0))
    }

    /// The whole receive path on an Action 5 Pro capture: DUML frames scanned out of raw datagrams,
    /// 0x00/0x27 chunks reassembled per request counter, the manifest decoded (A5P field order).
    func testAction5ProDatagramsReassembleAndDecode() {
        let raw = bytes(DJIFixtures.a5pInternal37)
        XCTAssertEqual(raw.count, 12_815)
        var answers: [UInt16: DJIListAnswer] = [1: DJIListAnswer(), 2: DJIListAnswer()]
        for frame in DUMLFrame.scan(raw) where frame.cmdSet == 0x00 && frame.cmdID == 0x27 {
            guard let chunk = DJIListCommands.Chunk.parse(frame.payload), var answer = answers[chunk.counter] else { continue }
            answer.absorb(chunk)
            answers[chunk.counter] = answer
        }
        XCTAssertEqual(answers[1]?.phase, .empty)            // no SD card: start frame, no data
        let internalAnswer = answers[2]!
        XCTAssertEqual(internalAnswer.phase, .done)
        XCTAssertEqual(internalAnswer.dataChunks, 13)
        XCTAssertTrue(internalAnswer.sawLast)
        XCTAssertEqual(DJIManifest.declaredCount(internalAnswer.bytes), 37)
        let records = DJIManifest.decode(internalAnswer.bytes)
        XCTAssertEqual(records.count, 37)
        XCTAssertEqual(records.first?.filename, "DJI_20261208164403_0133_D.MP4")
        XCTAssertEqual(records.first?.handle, 1_074_006_096)
        XCTAssertEqual(records.first?.size, 161_409_840)
        XCTAssertEqual(records.last?.filename, "DJI_20260816052636_0051_D.MP4")
        XCTAssertTrue(DJIManifest.hasEndMarker(internalAnswer.bytes))
        XCTAssertNil(DJIManifest.nextCursor(handles: records.compactMap(\.handle), recordCount: records.count,
                                            endMarker: true, current: DJIStore.internalStorage.newestCursor,
                                            newest: DJIStore.internalStorage.newestCursor))
    }

    func testListAnswerPhases() {
        var answer = DJIListAnswer()
        XCTAssertEqual(answer.phase, .silent)
        answer.absorb(DJIListCommands.Chunk(kind: .state, counter: 1, isLast: false, data: []))
        XCTAssertEqual(answer.phase, .waiting)
        answer.absorb(DJIListCommands.Chunk(kind: .data, counter: 1, isLast: false, data: [0, 0, 0, 0]))
        XCTAssertEqual(answer.phase, .streaming)
        answer.absorb(DJIListCommands.Chunk(kind: .data, counter: 1, isLast: true, data: [1]))
        XCTAssertEqual(answer.phase, .done)
        XCTAssertEqual(answer.bytes, [0, 0, 0, 0, 1])

        let chunk = DJIListCommands.Chunk.parse([0x4A, 0x01, 0xFA, 0x10, 0x02, 0x00, 0x0C, 0x00, 0, 0, 0xAB])
        XCTAssertEqual(chunk?.kind, .data)
        XCTAssertEqual(chunk?.counter, 2)
        XCTAssertEqual(chunk?.isLast, true)
        XCTAssertEqual(chunk?.data, [0xAB])
    }

    func testPagingCursor() {
        let newest = DJIStore.sd.newestCursor
        let handles: [UInt32] = (0..<45).map { 0x0010_0040 + UInt32($0) * 0x40 }
        // A full first page without an end marker: the next page starts at the lowest handle.
        XCTAssertEqual(DJIManifest.nextCursor(handles: handles, recordCount: 45, endMarker: false, current: newest, newest: newest),
                       0x0010_0040)
        // A short page, or one with the end marker, is the last one.
        XCTAssertNil(DJIManifest.nextCursor(handles: handles, recordCount: 20, endMarker: false, current: newest, newest: newest))
        XCTAssertNil(DJIManifest.nextCursor(handles: handles, recordCount: 45, endMarker: true, current: newest, newest: newest))
        // Later pages only take handles below the current cursor (pages overlap by one record).
        XCTAssertEqual(DJIManifest.nextCursor(handles: handles + [0x0020_0000], recordCount: 45, endMarker: false,
                                              current: 0x0010_0080, newest: newest), 0x0010_0040)
        XCTAssertNil(DJIManifest.nextCursor(handles: [0x0010_0080], recordCount: 45, endMarker: false,
                                            current: 0x0010_0080, newest: newest))
    }

    func testStoresAndRemotePhotos() {
        XCTAssertEqual(DJIStore.sd.counter, 1)
        XCTAssertEqual(DJIStore.internalStorage.counter, 2)
        XCTAssertEqual(DJIStore.internalStorage.newestCursor, 0x4000_0001)
        XCTAssertEqual(DJIStore(storageName: "sd1"), .sd)
        XCTAssertEqual(DJIStore(storageName: "in"), .internalStorage)
        XCTAssertEqual(DJIStore(counter: 2), .internalStorage)

        let record = DJIManifest.decode(bytes(DJIFixtures.oa6SD3))[0]
        let photo = DJIManifest.remotePhoto(record, store: .sd, timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(photo.id, "sd1/DCIM/DJI_001/DJI_20260817070219_0003_D.JPG")
        XCTAssertEqual(photo.kind, .jpeg)
        XCTAssertEqual(photo.size, 2_408_448)
        XCTAssertEqual(photo.cameraPath, "DCIM/DJI_001/DJI_20260817070219_0003_D.JPG")
        XCTAssertNotNil(photo.date)
        XCTAssertTrue(DJIManifest.isListable(record))
    }

    func testHTTPPaths() {
        let base = URL(string: "http://192.168.2.1")!
        XCTAssertEqual(DJIPaths.url(base: base, storage: 1, path: "DCIM/DJI_001/DJI_20260817070312_0001_D.MP4")?.absoluteString,
                       "http://192.168.2.1/v2?storage=1&path=DCIM/DJI_001/DJI_20260817070312_0001_D.MP4")
        XCTAssertEqual(DJIPaths.url(base: URL(string: "http://192.168.2.1/")!, storage: 0, path: "DCIM/A B.JPG")?.absoluteString,
                       "http://192.168.2.1/v2?storage=0&path=DCIM/A%20B.JPG")
        XCTAssertEqual(DJIPaths.dngPath(forMediaPath: "DCIM/DJI_001/X_D.JPG"), "DCIM/DJI_001/X_D.DNG")
        XCTAssertEqual(DJIPaths.thumbnailCandidates(thumbPath: "MISC/THM/DJI_001/X_D"),
                       ["MISC/THM/DJI_001/X_D.scr", "MISC/THM/DJI_001/X_D.thm"])
    }

    func testDJICameraIsAWirelessCamera() {
        XCTAssertEqual(CameraModel.djiAction6.route, .djiWiFi)
        XCTAssertTrue(CameraModel.djiAction6.supportsWiFiBrowsing)
        let defaults = UserDefaults(suiteName: "DJIManifestTests.\(UUID().uuidString)")!
        XCTAssertEqual(AppDefaults.baseURL(for: .djiAction6, defaults: defaults)?.absoluteString, "http://192.168.2.1")
    }
}
