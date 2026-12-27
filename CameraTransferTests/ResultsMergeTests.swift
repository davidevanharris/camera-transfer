import XCTest
@testable import CameraTransfer

/// Results sync merge laws, checked on many random documents (seeded, so a failure repeats). All data is
/// synthetic.
final class ResultsMergeTests: XCTestCase {
    /// SplitMix64: the same seed gives the same documents on every run.
    struct Random {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func int(_ range: ClosedRange<Int>) -> Int {
            range.lowerBound + Int(next() % UInt64(range.upperBound - range.lowerBound + 1))
        }
        mutating func pick<T>(_ values: [T]) -> T { values[int(0...(values.count - 1))] }
    }

    static let devices = ["aaaa", "bbbb", "cccc"]
    /// Few keys and few times, so random documents collide often (the interesting case).
    static let photos = (0..<6).map { ResultsPhotoKey.photos(sharedIdentifier: "sample-\($0)")! }

    static func randomDocument(_ r: inout Random) -> ResultsDocument {
        var document = ResultsDocument(device: r.pick(devices))
        for _ in 0..<r.int(0...6) {
            document.decisions[r.pick(photos)] = ResultsDecisionEntry(
                decision: r.pick(["keep", "reject", "undecided", "maybe-later"]), at: Int64(r.int(0...4)), by: r.pick(devices))
        }
        for _ in 0..<r.int(0...4) {
            let slot = ResultsAnalysisEntry.slot(photo: r.pick(photos), detector: r.pick(["", "animalModel"]))
            document.analyses[slot] = ResultsAnalysisEntry(version: r.int(5...8), detector: "", by: r.pick(devices),
                                                           json: "{\"s\":\(r.int(0...2))}")
        }
        for _ in 0..<r.int(0...3) {
            document.bestDays["2026-12-\(10 + r.int(0...2))"] = ResultsBestDayEntry(
                ranAt: Int64(r.int(0...3)), analysisVersion: r.int(6...7), photoCount: r.int(0...3),
                picks: (0..<r.int(0...2)).map { _ in "P:" + r.pick(photos) }, by: r.pick(devices))
        }
        for _ in 0..<r.int(0...3) {
            document.sessions[ResultsPhotoKey.session("s\(r.int(0...2))")] = ResultsSessionEntry(
                kind: "day", firstDay: "2026-12-20", lastDay: "2026-12-20", excludeFavorites: r.int(0...1) == 1,
                photoCount: r.int(0...3), burstsToReview: r.int(0...1) == 0 ? nil : r.int(0...3), analysisComplete: r.int(0...1) == 1,
                analysisVersion: 7, lastOpened: Int64(r.int(0...2)), by: r.pick(devices))
        }
        return document
    }

    /// Sections only (the writer's name of a merged document is chosen by the caller).
    func assertSameResults(_ a: ResultsDocument, _ b: ResultsDocument, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.decisions, b.decisions, "decisions: " + message, file: file, line: line)
        XCTAssertEqual(a.analyses, b.analyses, "analyses: " + message, file: file, line: line)
        XCTAssertEqual(a.bestDays, b.bestDays, "best days: " + message, file: file, line: line)
        XCTAssertEqual(a.sessions, b.sessions, "sessions: " + message, file: file, line: line)
    }

    func testMergeIsCommutativeAssociativeAndIdempotent() {
        var r = Random(state: 20261226)
        for round in 0..<3000 {
            let a = Self.randomDocument(&r)
            let b = Self.randomDocument(&r)
            let c = Self.randomDocument(&r)
            let ab = ResultsMerge.merge(a, b)
            assertSameResults(ab, ResultsMerge.merge(b, a), "commutative, round \(round)")
            assertSameResults(ResultsMerge.merge(ab, c), ResultsMerge.merge(a, ResultsMerge.merge(b, c)), "associative, round \(round)")
            assertSameResults(ResultsMerge.merge(a, a), a, "idempotent, round \(round)")
            assertSameResults(ResultsMerge.merge(ab, b), ab, "absorbs a repeat, round \(round)")
            XCTAssertEqual(ResultsMerge.merge(a, b), ResultsMerge.merge(b, a), "whole document, round \(round)")
        }
    }

    func testMergeNeverDeletesAKeyAndKeepsAWinner() {
        var r = Random(state: 7)
        for round in 0..<2000 {
            let a = Self.randomDocument(&r)
            let b = Self.randomDocument(&r)
            let merged = ResultsMerge.merge(a, b)
            XCTAssertEqual(Set(merged.decisions.keys), Set(a.decisions.keys).union(b.decisions.keys), "round \(round)")
            XCTAssertEqual(Set(merged.analyses.keys), Set(a.analyses.keys).union(b.analyses.keys), "round \(round)")
            XCTAssertEqual(Set(merged.bestDays.keys), Set(a.bestDays.keys).union(b.bestDays.keys), "round \(round)")
            XCTAssertEqual(Set(merged.sessions.keys), Set(a.sessions.keys).union(b.sessions.keys), "round \(round)")
            for (key, value) in merged.decisions {
                XCTAssertTrue(value == a.decisions[key] || value == b.decisions[key], "the result is one side's entry")
                // An explicit mark on either side means the result is explicit.
                if a.decisions[key]?.isExplicit == true || b.decisions[key]?.isExplicit == true {
                    XCTAssertTrue(value.isExplicit, "an explicit mark is never overwritten by undecided (round \(round))")
                }
            }
            for (slot, value) in merged.analyses {
                let best = [a.analyses[slot]?.version, b.analyses[slot]?.version].compactMap { $0 }.max()
                XCTAssertEqual(value.version, best, "the newer analysis version wins (round \(round))")
            }
        }
    }

    func testMergingManyDocumentsInAnyOrderGivesTheSameResult() {
        var r = Random(state: 99)
        for round in 0..<300 {
            let documents = (0..<5).map { _ in Self.randomDocument(&r) }
            let forward = ResultsMerge.merge(documents, device: "me")
            let backward = ResultsMerge.merge(documents.reversed(), device: "me")
            var shuffled = documents
            for index in stride(from: shuffled.count - 1, to: 0, by: -1) { shuffled.swapAt(index, r.int(0...index)) }
            XCTAssertEqual(forward, backward, "round \(round)")
            XCTAssertEqual(forward, ResultsMerge.merge(shuffled, device: "me"), "round \(round)")
        }
    }

    func testNewerDecisionWins() {
        let photo = Self.photos[0]
        var older = ResultsDocument(device: "aaaa")
        older.decisions[photo] = ResultsDecisionEntry(.keep, at: 100, by: "aaaa")
        var newer = ResultsDocument(device: "bbbb")
        newer.decisions[photo] = ResultsDecisionEntry(.reject, at: 200, by: "bbbb")
        XCTAssertEqual(ResultsMerge.merge(older, newer).decisions[photo]?.known, .reject)
        XCTAssertEqual(ResultsMerge.merge(newer, older).decisions[photo]?.known, .reject)
    }

    func testUndecidedNeverOverwritesAnExplicitMarkEvenWhenLater() {
        let photo = Self.photos[1]
        var kept = ResultsDocument(device: "aaaa")
        kept.decisions[photo] = ResultsDecisionEntry(.keep, at: 100, by: "aaaa")
        var cleared = ResultsDocument(device: "bbbb")
        cleared.decisions[photo] = ResultsDecisionEntry(.undecided, at: 9_000, by: "bbbb")
        XCTAssertEqual(ResultsMerge.merge(kept, cleared).decisions[photo]?.known, .keep)
        XCTAssertEqual(ResultsMerge.merge(cleared, kept).decisions[photo]?.known, .keep)
    }

    func testEqualTimesAreSettledTheSameWayOnBothDevices() {
        let photo = Self.photos[2]
        var a = ResultsDocument(device: "aaaa")
        a.decisions[photo] = ResultsDecisionEntry(.keep, at: 100, by: "aaaa")
        var b = ResultsDocument(device: "bbbb")
        b.decisions[photo] = ResultsDecisionEntry(.reject, at: 100, by: "bbbb")
        XCTAssertEqual(ResultsMerge.merge(a, b).decisions[photo], ResultsMerge.merge(b, a).decisions[photo])
        XCTAssertEqual(ResultsMerge.merge(a, b).decisions[photo]?.by, "bbbb")
    }

    func testNewerAnalysisVersionWins() {
        let slot = ResultsAnalysisEntry.slot(photo: Self.photos[3], detector: "")
        var old = ResultsDocument(device: "zzzz")
        old.analyses[slot] = ResultsAnalysisEntry(version: 6, detector: "", by: "zzzz", json: "{\"z\":1}")
        var new = ResultsDocument(device: "aaaa")
        new.analyses[slot] = ResultsAnalysisEntry(version: 7, detector: "", by: "aaaa", json: "{\"a\":1}")
        XCTAssertEqual(ResultsMerge.merge(old, new).analyses[slot]?.version, 7)
        XCTAssertEqual(ResultsMerge.merge(new, old).analyses[slot]?.version, 7)
    }

    func testAMarkFromALaterVersionIsCarriedUnchanged() {
        let photo = Self.photos[4]
        var later = ResultsDocument(device: "aaaa")
        later.decisions[photo] = ResultsDecisionEntry(decision: "maybe-later", at: 50, by: "aaaa")
        let merged = ResultsMerge.merge(later, ResultsDocument(device: "bbbb"))
        XCTAssertEqual(merged.decisions[photo]?.decision, "maybe-later")
        XCTAssertNil(merged.decisions[photo]?.known)
    }

    func testChangesListWhatArrived() {
        let photo = Self.photos[5]
        var base = ResultsDocument(device: "me")
        base.decisions[photo] = ResultsDecisionEntry(.keep, at: 10, by: "me")
        var incoming = ResultsDocument(device: "other")
        incoming.decisions[photo] = ResultsDecisionEntry(.keep, at: 5, by: "other")  // older: loses
        incoming.bestDays["2026-12-20"] = ResultsBestDayEntry(ranAt: 1, analysisVersion: 7, photoCount: 3, picks: [], by: "other")
        let changes = ResultsMerge.changes(from: base, to: ResultsMerge.merge(base, incoming))
        XCTAssertTrue(changes.decisions.isEmpty)
        XCTAssertEqual(changes.bestDays, ["2026-12-20"])
    }
}
