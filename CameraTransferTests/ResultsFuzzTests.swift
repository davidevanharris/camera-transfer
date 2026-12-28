import XCTest
@testable import CameraTransfer

/// Opening a damaged, huge or hostile results file (AirDrop, Files) never crashes, never hangs and never
/// changes this device's results. Seeded random bytes and synthetic documents only.
final class ResultsFuzzTests: XCTestCase {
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

    private struct Random {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ upper: Int) -> Int { Int(next() % UInt64(max(1, upper))) }
    }

    /// A real document with marks, a clear, analyses and a Best Photos day.
    private func sampleDocument() -> ResultsDocument {
        let a = device("fuzz-a")
        let shots = (1...12).map(ResultsSamples.file)
        a.mark(.keep, Array(shots.prefix(6)))
        a.mark(.reject, Array(shots.suffix(6)))
        a.advance(5)
        a.mark(.undecided, [shots[0]])
        for shot in shots { a.cache.store(ResultsSamples.analysis(), forKey: shot.rawValue) }
        return a.export()
    }

    func testRandomlyDamagedFilesNeverCrashAndNeverChangeLocalData() throws {
        let valid = try ResultsFileCodec.encode(sampleDocument())
        let json = try ResultsFileCodec.encodeJSON(sampleDocument())
        let pad = device("fuzz-pad")
        let mine = ResultsSamples.file(500)
        pad.mark(.keep, [mine])
        pad.cache.store(ResultsSamples.analysis(sharpness: 0.9), forKey: mine.rawValue)
        let marksBefore = pad.decisions.snapshot()
        var r = Random(state: 1227)
        for round in 0..<400 {
            var data = round % 2 == 0 ? valid : json
            switch round % 5 {
            case 0:  // flip bytes
                for _ in 0..<(1 + r.int(8)) { let i = r.int(data.count); data[i] = UInt8(truncatingIfNeeded: r.next()) }
            case 1:  // cut short
                data = data.prefix(r.int(data.count))
            case 2:  // garbage appended
                data.append(contentsOf: (0..<r.int(200)).map { _ in UInt8(truncatingIfNeeded: r.next()) })
            case 3:  // a slice from the middle
                let start = r.int(data.count)
                data = data.subdata(in: start..<min(data.count, start + r.int(400)))
            default:  // random bytes behind the real header
                data = ResultsFileCodec.magic + Data((0..<r.int(2000)).map { _ in UInt8(truncatingIfNeeded: r.next()) })
            }
            if let document = try? ResultsFileCodec.decode(data) {
                // Whatever survives decoding is applied by the normal rules: nothing of this device is lost.
                _ = pad.receive(document)
            }
        }
        let after = pad.decisions.snapshot()
        XCTAssertEqual(after[mine.rawValue], marksBefore[mine.rawValue], "this device's own mark is untouched")
        XCTAssertEqual(pad.cache.analysis(forKey: mine.rawValue)?.subjectSharpness, 0.9)
    }

    func testAFileThatInflatesPastTheLimitIsRefusedWithoutFillingTheMemory() throws {
        // 8 MB of spaces compress to a few kilobytes; with a 1 MB limit decoding stops early.
        let huge = Data(repeating: 0x20, count: 8 << 20)
        let bomb = ResultsFileCodec.magic + (try (huge as NSData).compressed(using: .lzfse) as Data)
        XCTAssertLessThan(bomb.count, 64 << 10)
        XCTAssertThrowsError(try ResultsFileCodec.decode(bomb, maxJSONBytes: 1 << 20)) { error in
            XCTAssertEqual(error as? ResultsFileCodec.ReadError, .unreadable)
        }
        XCTAssertNil(ResultsFileCodec.inflate(bomb.dropFirst(ResultsFileCodec.magic.count), limit: 1 << 20))
        // The same streaming inflater reads a real document exactly.
        let document = sampleDocument()
        let file = try ResultsFileCodec.encode(document)
        XCTAssertEqual(try ResultsFileCodec.decode(file), document)
        XCTAssertNil(ResultsFileCodec.inflate(Data(), limit: 1 << 20))
    }

    func testAHugeFileIsNotReadIntoMemory() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fuzz-huge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Huge.photoresults")
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: ResultsFileCodec.magic))
        // Sparse: takes no disk space, but says it is larger than any results file.
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(ResultsFileCodec.maxFileBytes) + 1)
        try handle.close()
        let pad = device("fuzz-huge")
        let started = Date()
        let outcome = await ResultsManualShare.open(url, engine: pad.engine)
        XCTAssertEqual(outcome.message, ResultsSyncWording.unreadable)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testTimesFromTheFarFutureOrBefore1970AreNotBelieved() throws {
        let pad = device("fuzz-time")
        let shot = ResultsSamples.file(7)
        pad.cache.store(ResultsSamples.analysis(), forKey: shot.rawValue)
        pad.mark(.keep, [shot])
        let key = ResultsPhotoKey.file(shot)!
        for hostile in [Int64.max, Int64.max - 1, ResultsTime.millis(Date()) + 365 * 86_400_000, -5, Int64.min] {
            var document = ResultsDocument(device: "hostile")
            document.decisions[key] = ResultsDecisionEntry(.reject, at: hostile, by: "hostile")
            document.bestDays["2026-12-20"] = ResultsBestDayEntry(ranAt: hostile, analysisVersion: 7, photoCount: 1, picks: [], by: "hostile")
            let decoded = try ResultsFileCodec.decode(try ResultsFileCodec.encode(document))
            XCTAssertTrue(decoded.decisions.isEmpty, "time \(hostile)")
            XCTAssertTrue(decoded.bestDays.isEmpty, "time \(hostile)")
            pad.receive(decoded)
        }
        XCTAssertEqual(pad.decisions.decision(for: shot), .keep, "the local mark is untouched")
        // A time a little ahead (another device's clock a few minutes fast) is fine.
        var near = ResultsDocument(device: "near")
        near.decisions[key] = ResultsDecisionEntry(.reject, at: ResultsTime.millis(Date()) + 300_000, by: "near")
        XCTAssertEqual(try ResultsFileCodec.decode(try ResultsFileCodec.encode(near)).decisions.count, 1)
    }

    func testTheLargestTimeInTheLedgerNeverStopsAMarkFromBeingSaved() {
        // A ledger that has seen the largest time (an older build accepted any time) keeps working.
        let pad = device("fuzz-ledger")
        pad.ledger.witness([Int64.max])
        let shot = ResultsSamples.file(8)
        pad.mark(.keep, [shot])
        XCTAssertEqual(pad.decisions.decision(for: shot), .keep)
        XCTAssertNotNil(pad.ledger.stamp(for: shot))
    }

    func testDeeplyNestedOrOddJSONIsRefused() {
        let deep = String(repeating: "[", count: 100_000) + String(repeating: "]", count: 100_000)
        let odd: [String] = [
            deep,
            #"{"format":"photo-super-app.results","version":1,"decisions":"nope"}"#,
            #"{"format":"photo-super-app.results","version":1,"decisions":{"Faaaa":{"decision":5}}}"#,
            #"{"format":"photo-super-app.results","version":1e400}"#,
            #"{"format":["photo-super-app.results"],"version":1}"#
        ]
        for text in odd {
            XCTAssertThrowsError(try ResultsFileCodec.decode(Data(text.utf8)), String(text.prefix(40)))
        }
    }
}
